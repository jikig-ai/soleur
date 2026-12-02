---
title: "fix(legal): the Article 30 register and compliance posture omit web-2's November 2026 serving history; CLO re-evaluation owed"
date: 2026-12-02
slug: fix-legal-web2-november-serving-register
branch: feat-one-shot-13173-web2-november-serving-register
issue: 13173
closes: 13173
type: fix
priority: p1
domain: legal
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# fix(legal): record web-2's November 2026 serving history in the Article 30 register and compliance posture

> **Review round, 2026-12-02 (CLO rulings D27-D36; #12983 re-ruling, comment 7342716040).** The owner classified the accounts: 511fee92 is an owner-controlled alias; 7bfce131, 27bb07d9, 45323ff5 and aaedd895 are team members (engagement basis not recorded); ed86d6d6 and 133b3805 are the owner's own account. No account that signed in during the last 14 days is arms-length. The post-mortem's "No external users" stands. Counsel is not advised now (D31). Two code findings were added: the working copy sits on each web host's unencrypted root disk (D27, #13365; public text qualified in this PR) and account deletion reaps only on the running host (D28, #13364); the DSAR export omits workspace files when the working copy is missing (D33, #13366). The audit is indexed in the breach register instead of waived (D30). Where this plan says "external", "non-owner" or "FIRED" for those accounts and triggers, read it as the planning-time position, superseded by those rulings.

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** 5 (Phase 2 register table, lint waiver, Observability, Sharp Edges, Acceptance Criteria inputs)
**Research method:** mechanical gate checks (deepen-plan 4.5-4.13), live verification of every cited issue/PR number and workflow run id, anchor verification in `model.c4` and the data-protection disclosure, a status-flip sweep of `knowledge-base/legal/`, and a read of `scripts/lint-legal-registers.sh` check (d). The plan had already been through a five-agent plan review and four CLO, one CPO and one CTO consultation in this session, so no further agent fan-out was run.

### Key Improvements
1. The lint waiver now names both copies check (d) compares (array + breach-register `## Excluded records` row + count restatement); the first draft named only the array, which would have failed the blocking lint.
2. The status-flip sweep found three more present-tense "store not live" claims (register L64/L84 (g)(14) cross-reference, L460 2026-09-15 marker, breach-register 8189 row); each now has a planned marker.
3. `## Observability` carries the 5-field block (the plan edits `scripts/` and `apps/web-platform/lib/legal/`, so the pure-docs exemption does not apply); its probe `bash scripts/lint-legal-registers.sh` printed `waiver-parity=ok` in 0.46 s.

### Verified Live (2026-12-02)
- Issues/PRs: #5274, #6976, #12910, #12983, #12986, #13173 OPEN; #6588, #6931, #7349, #8094, #9372, #12167, #12363, #13159 CLOSED; PRs #5893, #8442, #11304, #12613, #13169 MERGED; #13348 OPEN (draft).
- Runs: 41269242088 (CF LB overlay, 11-01), 42040718425 and 42042079868 (git-data cutover, 11-05 13:59Z and 14:08:13Z; flip run steps "Flag precheck", "Flip preconditions", "Write GIT_DATA_STORE_ENABLED" all success), 42488889045, 43862065138, 44304068922, 44320672915 (CF LB overlay), all `success`.
- Anchors: the three `model.c4` description strings and the DPD "single user-serving host" sentence each occur exactly once (canonical and mirror).
- CTO C3: no code reads the register's PA-36/PA-2 status text; `git-data-wipe-access.test.sh` pins only the PA-36 (f) standing sentence, which this plan does not touch.
- Rule ids cited (`hr-no-ssh-fallback-in-runbooks`, `wg-when-deferring-a-capability-create-a`) are active in AGENTS.md.

### Gates
4.5 network (no trigger), 4.55 downtime (no trigger: no host, DB or deploy change), 4.6 User-Brand Impact (pass), 4.7 Observability (pass after the block was added), 4.8 PAT (no match), 4.9 UI wireframe (no UI surface), 4.10 encryption posture (no new store or connection; existing stores are described, not introduced), 4.11 guard contract (a waiver row is not a new guard), 4.12 Scope Check (pass), 4.13 task design (no autonomous task).

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Several cells of the Article 30 register and one cell of the compliance posture still describe the second web host (web-2) as a standby that was never pooled and carries no personal data. The repository's own run records and decisions show web-2 joined the load-balancer pool and served requests during November 2026. This plan measures what web-2 actually served, corrects those cells in place with dated markers, and records the legal re-evaluation that the July counsel-review trigger required when web-2 was pooled.

## Research Insights

Quoting note: several register anchors contain a hyphenated "out ... of ... band" adjective that the plan-write guard rejects as an infrastructure framing. Anchors below quote only the tail after that word ("standby at serving-weight 0 ..."); the work phase reads the full anchor from the file.

### Premise Validation (Phase 0.6)

- #13173 OPEN, no comments; draft PR #13348 is this branch's own vehicle (collision pre-check hit = self; the three foreign `test-all.sh` processes belong to an unrelated worktree, `feat-one-shot-8124-logtail-source-decline`).
- #12983 OPEN (PR #13169 merged 2026-12-02 re-adds Load Balancing drained and dispatch-only; it touched neither legal file). #12910 OPEN. #12986 OPEN (still holds items 2-3: one owner-authorized serve dispatch + one owner proof turn; comment of 2026-11-29 says both wait on #12983 and #13159). #13159 CLOSED.
- Cited stale phrases confirmed on the branch tip (== origin/main at eafc30cbae): register lines 61, 62, 81, 85, 460; posture line 137. Repo research found more (inventory below).
- The re-evaluation trigger is the frontmatter `re_evaluation_triggers` at line 16 of `knowledge-base/legal/audits/2026-07-counsel-review-6459.md`. It names FOUR limbs relevant here, not one: (a) "web-2 ... taken into the serving rotation at weight>0 / added to a cloudflare_load_balancer pool"; (b) "re-run the transfer / balancing analysis at the ADR-068 Phase-3 GA flip, when the DRAFTED cross-host-replication row becomes present-tense"; (c) "any user personal data landing on web-2's /workspaces volume BEFORE its LUKS-at-rest cutover (#6931) completes"; (d) "the inter-host replication leg activating on a lawful basis other than Art. 6(1)(b) or introducing a new recipient". Limb (a) fired 2026-11-08; whether (b)/(c)/(d) fired is part of the CLO ruling (replication-success lines were logged on web-2, see below).
- The runbook hold is real: `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`, section "## Fresh create on the Soleur account (2026-11-29, #12983)", line ~525: "Legal hold: no dispatch until a PR has merged that corrects web-2's 2026-11 serving history in the Article 30 register and compliance posture and files the CLO re-evaluation of the 2026-07-counsel-review-6459.md pool trigger. The work is #13173." Release predicate = this PR merged, carrying both the corrections and the filed re-evaluation.

### Measured serving history (self-pulled, read-only, 2026-12-02)

Sources: `gh run view <id> --log` on `cf-lb-overlay.yml` runs; Better Stack via `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh` (`host_name='soleur-web-2'`, container `soleur-web-platform`; web-2 rows retained from 2026-09-24, so all of November is covered); Sentry events mapped by web-2 container hostnames; the 2026-11-18 post-mortem. Query SQL kept in the session scratchpad (not committed).

| Interval (UTC) | web-2 state | Evidence |
|---|---|---|
| 2026-11-01 04:12 | LB created (web-1 only) | run 41269242088 |
| before 11-08 → 11-08 14:38:32 | pool member, weight 0 (join time not found) | run 42488889045 plan `weight = 0 -> null` |
| **11-08 14:38:32 → 11-16 11:58:21** (~7 d 21 h) | **serving, weight 1** | run 42488889045 `+ weight = 1` / `Apply complete! ... 1 changed` (re-verified this session); dispatch reason "N=0 live sessions" |
| 11-16 11:58:21 → 11-18 12:44:04 | drained, weight 0 | run 43862065138 (drain for the #12613 replace); run 43862798565 replaced web-2's server but KEPT `/workspaces` volume 107059048 |
| **11-18 12:44:04 → 11-18 14:08:06** (~84 min) | **serving, weight 1** | run 44304068922 (owner-authorized AC-P3 proof); drain run 44320672915; post-mortem `knowledge-base/engineering/operations/post-mortems/2026-11-18-web-2-serve-roster-key-lease-id-mismatch-postmortem.md` |
| 11-18 16:23:52 → today | no LB at all; `app.soleur.ai` → web-1 only | zone moved to the Soleur Cloudflare account (ADR-329); no `cf-lb-overlay` run since |

Request-driven Better Stack rows on web-2 (zero outside the two windows from 11-01):

| Window | GitHub webhook | Resend inbound | Cron dispatch | Claude cost rows (user-driven) | minutes with live agent session |
|---|---|---|---|---|---|
| Serve 1 | 1400 (982 deliveries) | 189 (~20 deliveries, 11-11 22:58 → 11-12 16:37) | 1950 | 103 (7) | 19 |
| Serve 2 | 21 | 0 | 15 | 1 (0) | 11 |

Data categories that reached web-2:

- **Conversation content — MEASURED.** 7 user-driven `cc-soleur-go` turns (~$4.52) across 3 conversations, 11-08 21:32 → 11-09 20:35. web-1 later logged "Persisted session has zero messages" for one of them, so the session file was written on web-2 (inferred).
- **Workspace files / git — MEASURED.** "git-data overlay skipped ... rescue branch" (11-08 21:31), three `git_data_replication_success=1` lines, `workspaces_populated=true` 11-09 06:01 → 11-10 23:59. The volume was kept across the 11-16 server replace, so owner workspace data may still be on it (INFERRED; not probed — host probes are excluded by `hr-no-ssh-fallback-in-runbooks`).
- **Inbound email — MEASURED as received.** ~20 Resend deliveries; every one failed at `inngest.send` and released its dedup row (content in memory only; redelivery processed elsewhere — INFERRED). These carry third-party senders' data.
- **GitHub webhooks — MEASURED.** Every founder-id-bearing row is the owner's id; 9 rows "no founder for installation_id 130018654 — 404" (installation owner UNKNOWN). Payloads carry contributor/bot handles (INFERRED contents).
- **Request metadata / IPs / auth cookies — INFERRED.** No app access log; old-account LB analytics zone is `status=moved`.
- **Attachments — UNKNOWN.**
- **Whose data — CORRECTED by M6 below.** A first pass (too few log fields) resolved only owner/founder hashes on web-2. The M6 census found more: the owner (hash `0b53517b`, `EMAIL_TRIAGE_OWNER_USER_ID`), the founder account (hash `ed86d6d6`), the Soleur-owned synthetic live-verify principal (hash `133b3805…` = `LIVE_VERIFY_EXPECTED_UID`, ADR-064; 4 BYOK `decrypt_failed` rows in Serve 1), and an UNRESOLVED account, hash `511fee92…`, with 5 rows on web-2 on 2026-11-18 12:47:47-12:59:19 (the `agent-readiness-self-stop gitKind=absent` turn the post-mortem and #12910 call "the owner's workspace", then `tenant-jwt otp_expired` and a fail-closed `git-data-authz` write-deny). Sentry 11-01 → 12-02: 1469 web-2 error events, exactly 1 carrying a user id (owner, 11-10 17:21:47). Hash method: `hashUserId` in `apps/web-platform/server/observability.ts` (HMAC-SHA256 with `SENTRY_USERID_PEPPER`, 12 hex chars); computed locally, nothing printed.
- **At rest.** The register's own `[Superseded 2026-10-11 (#9372)]` markers record web-2's volume 107059048 as LUKS-formatted and opened (`luks=1 luks_arm=opened escrow=ok`), i.e. before both windows. #13159 (CI LUKS evidence red) is closed.

### Stale-claim inventory (repo research; CLO accepts/rejects each in the ruling)

`knowledge-base/legal/article-30-register.md`:

| Line | Row | Stale phrase (anchor tail) |
|---|---|---|
| 61 | PA-1 (d) Recipients | "standby at serving-weight 0 currently processing no personal data"; `[Updated 2026-10-01 (#6931, ADR-263), as to web-2:` body "never pooled" |
| 62 | PA-1 (e) Transfers | "web-2 currently processes no personal data (serving-weight 0;"; two `[Superseded 2026-10-11 (#9372)]` bodies "web-2 is not routed any personal data (serving weight 0, no DNS or load-balancer route" |
| 64, 84 | PA-1 (g), PA-2 (g) TOMs | "`hcloud_volume.workspaces` itself remains for web-2 (serving-weight 0, intended empty, contents unprobed, #6931)" |
| 80 | PA-2 (d) | "standby at serving-weight 0 currently holding no workspace files" |
| 81 | PA-2 (e) | "web-2 serves no traffic (serving-weight 0, ADR-143 D2)"; "currently holds **none**" |
| 85 | PA-2 cross-host replication row (DRAFTED / NOT-YET-ACTIVE) | "it serves no traffic and holds no workspace files"; "asserts NO present-tense inter-host transfer"; marker bodies as at 62 |
| 193 | PA-8 (e) | "a `cpx22`" ... "standby at serving-weight 0" |
| 460 | Vendor mapping, Hetzner | "at serving-weight 0 that processes no personal data"; `[2026-08-01 UPDATE (Ref #6588)]` "serves no user traffic and stores no user data" |
| 590, 651 | PA-28 / PA-30 | "soleur-web-2 unconfirmed" (window ends 2026-10-28, before the serve windows) |

`knowledge-base/legal/compliance-posture.md`: line 137 (Vendor DPA Status, Hetzner: "never pooled", "not routed any personal data"); lines 202, 203, 205 (Active Items TS-1 / T-1, #5274, OPEN, described as gating the GA flip: "holds no personal data", "held at serving weight 0 by the anti-pooling gate"). `last_updated: 2026-11-18` frontmatter.

Same class outside the two files: `knowledge-base/legal/breach-register.md:144`; `knowledge-base/legal/legitimate-interest-assessments/2026-07-07-beta-crm-lia.md:122`, `.../2026-06-15-outbound-email-authority-lia.md:247`; the public trio `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` (+ mirrors `plugins/soleur/docs/pages/legal/`), where web-2 appears ONLY inside dated "Previous: <date>" Last-Updated changelog entries ("A different second host was added in Helsinki (`hel1`) on July 27, 2026 as an" ... "standby: it is not in the serving path, holds no user data"). Engineering records with the same stale sentence: ADR-263 line ~860 (2026-10-11 addendum); ADR-143 line 323 cites "#12167" for the 11-08 serve where ADR-068 line 1552 cites #12363.

### Conventions and gates

- Marker forms in use: `[Updated YYYY-MM-DD (#N, ADR-X), as to "…": …]` and `[**Superseded YYYY-MM-DD (#N), as to "…":** …]` (~117 Superseded markers in the register). Append-only: never rewrite the original sentence or an earlier marker body.
- `scripts/lint-legal-registers.sh` (+ `.test.sh`, blocking in `scripts/test-all.sh`) scopes both files: bans standalone unresolved-work marker tokens, checks canonical-source pointers, audits/** integrity. It does not check marker shape. `scripts/lint-art30-reverification.sh` is PA-8 log-driver specific (manifest `knowledge-base/legal/art30-reverification-triggers.yml` has no web-2 site). `.markdownlint.json` disables MD013.
- Public trio edits would pull in `apps/web-platform/lib/legal/legal-doc-shas.ts` re-pins, `apps/web-platform/test/legal-doc-consistency.test.ts` mirror/Last-Updated identity, and the `enforce-legal-lockstep` job in `.github/workflows/pr-quality-guards.yml`.
- Ship's Counsel-Review CLO-Attestation gate (`plugins/soleur/skills/ship/references/counsel-review-clo-attestation.md`) fires on a `knowledge-base/legal/` diff under a `single-user incident` plan and writes/attests `knowledge-base/legal/audits/<YYYY-MM>-counsel-review-<issue>.md` → `2026-12-counsel-review-13173.md`. The re-evaluation record lands in that same file so one artifact carries both the trigger re-evaluation and the attestation.
- ADR-068 line 1552 "Addendum — 2026-11-08 (#12363): web-2 serves at weight 1"; line 1663 (2026-11-29) "web2_lb_weight defaults to 0"; ADR-329 line 146 "ADR-068's web-2-at-weight-1 serving state does not hold until LB is re-enabled (#12983)". `apps/web-platform/infra/variables.tf` `web2_lb_weight` default 0 (validated 0|1); `cloudflare-lb.tf` `local.web_lb_gate`; `lb-weight-gate.sh` condition B needs the LUKS cutover marker with `SOAK_FLOOR_DAYS=3`.

### Institutional learnings applied

- `2026-09-27-a-status-flip-sweep-must-include-the-legal-registers-that-state-the-mechanism.md` — a counsel-review trigger fired 11 days unrecorded; CLO ruled an append-only tense-only marker plus a dated discharge note. Same shape here.
- `workflow-issues/2026-10-15-the-flip-pr-ran-the-verification-and-left-the-sentence-saying-it-was-never-run.md` (sharp edge) — sweep NEGATIVE claims by paraphrase ("holds no", "serves no", "intended empty", "not routed", "never pooled", "no load-balancer route"), not only one wording.
- `2026-05-18-plan-citation-and-ac-grep-brittleness-on-legal-doc-prs.md` — keep each multi-word anchor on one source line; ACs grep with `-F` on single-line anchors.
- `workflow-patterns/2026-08-09-legal-decisions-route-to-clo-not-operator.md` — legal posture goes to the CLO agent; external counsel is a separate escalation and engaging it is an operator money decision.
- `2026-07-13-web-2-fsn1-...` and `2026-07-03-brainstorm-re-verify-adr-deferral-triggers-against-live-state.md` — measure from Sentry/Better Stack/run logs; re-check triggers against live state.
- Long-line hazard: an `-E '.{0,300}X.{0,300}'` grep over the 46k-char public-page lines hung >120 s this session; use `grep -F -n | cut -d: -f1` or Python slicing.

### Property List (Phase 0.6b)

- P1: Every present-tense legal record about web-2 is true as of the merge date and does not erase the dated November history.
- P2: A reader of the two legal files can see when web-2 served, which data categories reached it, and whose data.
- P3: The fired re-evaluation trigger(s) of the 6459 audit have a recorded CLO re-evaluation (transfer, Art. 6, Art. 32 incl. LUKS) that the runbook hold can point at.
- P4: There is a recorded ruling on whether external counsel is needed before the next weight>0 flip (#12986).
- P5: Dated audits stay untouched.
- P6: The records of the git-data store going live (2026-11-05) are true wherever they are stated: the register (PA-2 replication row, PA-36) and the C4 model (CTO row C1).

### Cut List (Phase 0.6b)

- "A new lint/CI gate that detects a fired counsel-review trigger" → buys "the next trigger is not missed", which is not one of P1-P5 and no ask names it → not built here; routed to the CLO (row D11), which ruled a follow-up issue (Issue C).
- "Extend `art30-reverification-triggers.yml`" → PA-8 log-driver manifest; does not cover counsel-review triggers → cut.
- "Read live Cloudflare / probe web-2's volume" → live LB does not exist (zone moved); a volume probe would need host shell access (`hr-no-ssh-fallback-in-runbooks`) → cut; recorded as INFERRED instead.
- "Edit the July 6459 audit to mark the trigger discharged" → explicitly excluded by the issue ("leave the dated audits alone"); the new audit file carries it.

### Functional overlap / community discovery

Skipped: the deliverable is an in-repo legal-record correction (Markdown in `knowledge-base/legal/`); no skill, agent or stack capability is being built, so no registry artifact can overlap.

### Post-ruling measurements M1-M6 (read-only, 2026-12-02, asked for by the CLO ruling)

Queries: `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh` (web/inngest source `t520508_soleur_inngest_vector_prd_3`; git-data host source `t520508_soleur_git_data_prd_logs`). SQL files stayed in the session scratchpad; the work phase re-runs the few it cites (Phase 1).

| # | Read | Result |
|---|---|---|
| M1 | `SYSLOG_IDENTIFIER='luks-monitor'`, host `soleur-web-2`, per UTC day 11-08..11-18 | 2 OK / 0 non-OK every day (one nightly run logged twice). Sample 2026-11-12 00:08:02 "OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable ...)". `workspaces-luks-reopen` "luks_arm=opened escrow=ok" at 11-08 19:13 and the 11-16 replace boot. CI `workspaces-luks-verify.yml` green 11-08..11-15; 11-16 run 43868653055 failed, rerun 43873002585 green; 11-18 run 44313760509 green. |
| M2 | latest `relay_probe` on web-2 | `workspaces_populated=1` only 2026-11-09T06:01:28Z → 2026-11-10T23:59:27Z; 0 at 11-16 12:04 (pre-replace), 12:08:38 (post-replace) and the latest row 2026-12-02 08:56:48. Counts root dirs of `/workspaces` only (`server/readiness.ts` `isWorkspacesPopulated`); worktrees log under `/var/lib/soleur/worktrees/<id>`, so 0 does not prove worktrees or session files are gone. |
| M3 | the 20 failed Resend deliveries | Same 20 Svix ids failed `inngest.send` on BOTH hosts in the same window (Inngest send outage, not web-2). All 20 reached Inngest later as `resend-<svixId>` (11-12 18:03:50 → 11-13 03:19:48): 20/20 processed. Accepting host of each redelivery unknown (success does not log). Payload is metadata only per `app/api/webhooks/resend-inbound/route.ts`. |
| M4 | `GIT_DATA_STORE_ENABLED` + replication rows | Doppler prd `true`. Startup lines `git_data_store=disabled` on both hosts until 11-05 14:03, `enabled` from 11-05 ~14:12 to today on BOTH hosts. `git_data_replication_success=1`: web-1 6 markers (11-05 14:28:35 → 11-09 16:34:35), web-2 3 markers (11-08 21:36:26 → 11-09 20:46:52). The marker is capped at one per 60 s per process: it proves at least one push, not a count. **The PA-36 store and the PA-2 replication leg have been live fleet-wide since 2026-11-05, before web-2 served.** |
| M5 | git-data host LUKS | Latest LUKS-bearing row 2026-10-31 07:31:03 `stage=boot_complete` `luks_mounted=yes luks_reopen_unit=yes fence_on_mapper=yes`; November has only `SOLEUR_GIT_DATA_LIVENESS ok` (latest 12-02 08:53) and 5 GC rows. No later boot row → LUKS state inferred unchanged. |
| M7 | provenance of the store flip (CTO, `gh run view 42042079868`) | `git-data-cutover.yml mode=flip`, 2026-11-05T14:08:13Z, owner-started; every precondition step succeeded (flag precheck, flip preconditions, host-side store-empty proof, freeze, flag write, per-host assertion, replication probe, `GIT_DATA_LUKS_CUTOVER_AT` write); redeploy 42040718425 at 13:59Z before it. The flip followed the procedure; #5274 stays open for the GA soak and the plaintext wipe. |
| M6 | whose workspaces were pushed / reached web-2 | Store's weekly GC repo count 0 (11-01), 2 (11-08, 11-15), 3 (11-22, 11-29). Web-side git-data rows name three workspace hashes: owner `0b53517b`, unresolved `511fee92` (made the FIRST store write, web-1 11-05 14:28:35; a web-1 push failed 11-17 15:47; 5 rows on web-2 on 11-18), unresolved `7bfce131` (web-1 only, 11-16 14:59-15:06, "failed to configure the git-data remote"). All three web-2 pushes resolve (measured or inferred) to the owner workspace. Unresolved on web-1 only: `aaedd895`, `27bb07d9`, `45323ff5`. Neither `511fee92` nor `7bfce131` matches any UUID in the 16 Doppler configs. **Strict verdict: non-owner present.** *(Re-classified 2026-12-02, #12983 re-ruling, comment 7342716040: 511fee92 is an owner-controlled alias and 7bfce131 a team member; no arms-length account; D36.)* |

## Research Reconciliation — Issue vs. Measured Reality

| Issue / record claim | Reality (measured 2026-12-02) | Plan response |
|---|---|---|
| "web-2 was in the GA pool by 2026-11-01" | LB created 11-01 04:12 with web-1 only; web-2 was a pool member at weight 0 by 2026-11-01 (ADR-068 addendum 2026-11-01, verified live); exact join not read | Markers date serving from the first measured weight>0 (11-08 14:38:32Z) and state the weight-0 membership as "by 2026-11-01, exact join not read" |
| "served from 2026-11-08 ... again on 2026-11-18" | Two windows: 11-08 14:38:32 → 11-16 11:58:21 and 11-18 12:44:04 → 14:08:06; no LB since 11-18 16:23:52 | Exact windows go into clause E |
| "one owner turn reached it on 2026-11-18 (#12910)"; post-mortem "No external users" | The 11-18 turn's workspace hash is `511fee92`, not the owner's; class unresolved | Phase 1.1 classifies it (minimised read); post-mortem gets an appended dated correction; #12910 gets a comment |
| Register PA-2 replication row "DRAFTED / NOT-YET-ACTIVE"; PA-36 "Declared, not live ... the store holds no repository"; C4 `gitDataStore` "EMPTY until the LUKS cutover" | Store flipped live by `git-data-cutover.yml mode=flip` run 42042079868 (2026-11-05T14:08Z, full precondition chain); first write 14:28:35Z by `511fee92`; ~3 repositories at the 11-29 GC | In scope (CLO D5a, CTO C1): Superseded markers on L85, PA-36 Status and the PA-36 (g) opening; C4 description edits + ADR-239 addendum; (e) re-run in the new audit; (f) + class (ii) LIA on Issue A |
| #13159 "web-2 LUKS evidence is RED" | Red 2026-11-29 on `probe_stale`, after both windows; closed green 11-30. M1: LUKS OK every day of both windows | Audit cites M1, not #13159 |
| "weight 0" = no traffic (D15's first rationale) | ADR-068 addendum 2026-11-29 (CTO D1): "Weight 0 is not a wall"; a weight-0 origin takes requests on failover | CLO D18: counsel still does not block this merge, on the no-new-recipient/transfer/category rationale; DPD "single user-serving host" sentence fixed in this PR; the post-`ga-overlay` register sweep becomes a legal step |
| Issue scope "both files" | CLO/CTO add PA-36, breach-register, two LIAs, the post-mortem appendix, the runbook condition, the DPD sentence, the lint waiver, C4 + ADR-239, and (conditionally) the Privacy/GDPR Policy retention bullets | Each mapped in the Scope Check with its ruling row |

## Problem Statement

The internal GDPR records say three things that stopped being true in November 2026: that web-2 never served and holds no personal data; that the cross-host replication leg and the git-data store (PA-36) are not live; and (in the 11-18 post-mortem the register leans on) that only the owner was affected. The July counsel-review audit made the first pooling and the replication leg's activation explicit re-evaluation triggers. Both fired, on 2026-11-05 and 2026-11-08, and neither was recorded. The C4 model repeats the "store is empty" claim. Until the records are corrected and the re-evaluation is filed, the runbook holds the `ga-overlay` dispatch that recreates the load balancer (web-2 at weight 0) on the Soleur Cloudflare account.

## Proposed Solution

1. **Phase 1 — finish the evidence and file the follow-up issues** (read-only reads; GitHub issue writes only): classify the five unresolved account hashes with the CLO's minimised read; read PA-36 (g)(3) and the public retention bullets; read the 11-18 12:47-12:59 rows for a dropped user message; read web-2's deployed image on 11-08; file Issues A-C (and D if an erasure gap is found) so markers can cite real numbers.
2. **Phase 2 — correct the records in place**: append dated markers (never deleting or rewriting existing text) in the register, compliance posture, breach register, two LIAs and the post-mortem; C4 description edits + `model.likec4.json` regeneration + ADR-239 addendum; the DPD sentence (public, lockstep); the lint waiver.
3. **Phase 3 — one CLO spawn** finalises wording and writes the re-evaluation audit as a DRAFT; ship's Counsel-Review gate attests it.
4. **Phase 4 — conditional** Privacy Policy / GDPR Policy retention bullets (only if Phase 1.2/1.3 say so).
5. **Phase 5 — runbook condition and follow-through.**

## Implementation Phases

### Phase 1 — Evidence completion and follow-up issues

1.1 **Account classification (CLO D13, D22).** One service-role, read-only SELECT of `id, created_at` from prd `auth.users` (Supabase prd credentials from Doppler `prd`, never printed). For the owner-alias test only, the email domain may be compared in memory, never selected into output. Hash every id in memory with `hashUserId` semantics (`apps/web-platform/server/observability.ts`: HMAC-SHA256, key `SENTRY_USERID_PEPPER`, first 12 hex) and compare to `511fee92`, `7bfce131`, `aaedd895`, `27bb07d9`, `45323ff5`. Output per hash: `<hash prefix> <class> <created_at YYYY-MM>`, class ∈ {owner-controlled alias, Soleur synthetic, external (measured), external (fail-closed: not read), external (fail-closed: unmatched)}. Run it from a script in the session scratchpad; commit nothing from it. **Never print, log or commit an id, email or name.** For an unmatched hash, read the git-data erasure-failure rows for it (Better Stack `op=git-data-bare-repo-erasure` / Sentry `art17_erasure_incomplete`); if a deleted account's repository is still in the store, record an Art. 17 / Art. 5(1)(e) finding in the audit, file **Issue D** (P1 erasure re-drive) and add it to the counsel questions (CLO D22; not a breach unless accessed). `aaedd895`, `27bb07d9`, `45323ff5` appeared on web-1 only: their classes go into the audit only.
1.2 **PA-36 (g)(3) state.** Read the whole (g)(3) item and every marker on it in the PA-36 (g) cell (python slicing; ~40k chars). Known: "Application-layer erasure boundary — OPEN" with a 2026-09-28 marker about the Sentry rule; #8094 is CLOSED (2026-09-20, PR #8442). Decide closed/open from the cell text plus PR #8442's diff.
1.3 **Public retention bullets.** Read the retention/erasure bullets of `docs/legal/privacy-policy.md` (the "When you delete your Web Platform account, the deletion asks the repository store to remove the copy" paragraph) and `docs/legal/gdpr-policy.md` (same subject) and decide whether they cover the store copy. `grep -F -n | cut -d: -f1` and python slicing only.
1.4 **Dropped-message check (CLO D14).** Read the 11-18 12:47:47-12:59:19 web-2 rows for hash `511fee92` and decide whether a user-sent message was dropped.
1.5 **web-2's image at 11-08 (CLO D20).** From the ci-deploy logs / release runs, read the image web-2 ran when Serve 1 began and whether it predates PR #11304; if the read fails, the markers say "image not read".
1.6 **Cite, do not re-measure.** The audit cites the source + query shape + result from the M1-M7 table. Re-run a query only if its scratchpad SQL is gone and the audit quotes a number that could have changed; commit no query output.
1.7 **File the follow-up issues now** (so Phase 2 markers cite real numbers), each with `Ref #13173`, a closing criterion and a milestone from `knowledge-base/product/roadmap.md`. Run the AC7 identifier regex on each body before posting.
  - **Issue A** — "legal: PA-36 (f) backup-retention reading, class (ii) LIA, and the item-by-item PA-36 (g) re-run for the live git-data store (live since 2026-11-05)" (CLO D5a, D23). Closes when the CLO files those records.
  - **Issue B** — "legal: pre-dispatch conditions for the next web-2 weight>0 serve (#12986)". Body points at the runbook standing condition (Phase 5.1) as the source of truth instead of restating it, and adds the CPO's product requirement "no session or history loss across hosts" (web-1 logged "Persisted session has zero messages" after Serve 1; the CTO decides how at #12986). Closes when the runbook condition holds for the next dispatch. Then `gh issue edit 12986 --add-blocked-by <B>`.
  - **Issue C** — "legal: counsel-review `re_evaluation_triggers` have no event binding" (CLO D11/D11a): bind the pool trigger to the `ga-pool-update` serve arm and the store trigger to the `GIT_DATA_STORE_ENABLED` flip as fail-closed preconditions; inventory other audits' triggers; cite both misses (2026-11-05 flip, 2026-11-08 pooling). Closes when the binding ships.
  - **Issue D** — only if 1.1 finds an erasure gap (above).

### Phase 2 — In-place corrections

Rules for every legal edit: insert the marker immediately after the sentence (or earlier marker) it corrects, inside the same table cell, on the same physical line, by python string insertion after the exact anchor (never a regex `sed` across a 10-40k-char cell); never delete or reword existing characters; date `2026-12-02` unless the work happens later (then that day, consistently); keep every quoted anchor verbatim (including backticks) and on one line; fill every `<class>` / `<issue>` slot before committing (AC12).

**Clause E** (CLO D7 + D16 + D18 wording) is written in full ONCE, in the PA-1 (e) marker:

> web-2 (`soleur-web-2`, cpx22, `hel1`) served at Cloudflare load-balancer weight 1 from 2026-11-08T14:38:32Z to 2026-11-16T11:58:21Z (serve run 42488889045, drain run 43862065138) and from 2026-11-18T12:44:04Z to 14:08:06Z (owner-authorized, runs 44304068922/44320672915). In those windows it processed conversation content and workspace files of the owner and of at least one other account (hash 511fee92, class `<class>`), rows of the Soleur synthetic live-verify principal (ADR-064), request metadata (inferred; no access log) and third-party data in transit (inbound-email metadata, GitHub handles), under the same Hetzner AVV in `hel1`: no new recipient and no transfer. It has served no request-driven traffic since 2026-11-18T14:08:06Z (read 2026-12-02); once a pool is re-created (#12983) it can receive requests at weight 0 on failover. Re-evaluation: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`.

Every other Group A marker (CLO D21): `[**Superseded 2026-12-02 (#13173), as to "<anchor>":** <one sentence stating the fact that falsifies this anchor, naming both serve windows with dates>; see the PA-1 (e) marker of 2026-12-02 (#13173). <tail>]`. Markers in `compliance-posture.md` say "see `article-30-register.md`, PA-1 (e) marker of 2026-12-02 (#13173)".

`knowledge-base/legal/article-30-register.md` (anchors are content anchors; line numbers are as of eafc30cbae):

| Cell | as-to anchor(s) | Tail |
|---|---|---|
| PA-1 (d) Recipients (L61) | the standby sentence ending "currently processing no personal data" and the 2026-10-01 marker's "never pooled" | none |
| PA-1 (e) (L62) | "web-2 currently processes no personal data" and both #9372 bodies "web-2 is not routed any personal data" | full clause E, then the CLO D3b residual-data text (root dirs populated 2026-11-09T06:01:28Z → 2026-11-10T23:59:27Z, empty since 2026-11-16T12:04Z; worktrees/session files not measured; replaces destroyed the serving hosts' root disks; mount layout not checked; Hetzner post-deletion retention under its AVV) |
| PA-1 (g) and PA-2 (g) (L64, L84) | "serving-weight 0, intended empty, contents unprobed"; and (deepen sweep) the "PA-36 (g)(14), which is DRAFTED / NOT-YET-ACTIVE" cross-reference (use that long anchor; the bare token recurs) | "The volume was populated (`workspaces_populated=true` 2026-11-09T06:01Z-2026-11-10T23:59Z) and LUKS-backed and opened on every day of both windows (luks-monitor, 2 OK / 0 non-OK per day)." |
| PA-2 (d) (L80) | "currently holding no workspace files" | none |
| PA-2 (e) (L81) | "web-2 serves no traffic (serving-weight 0, ADR-143 D2)" and "currently holds **none**" | none |
| PA-2 cross-host replication row (L85) | the row's "DRAFTED / NOT-YET-ACTIVE" heading phrase (use the L85-specific wording, not the bare token), "asserts NO present-tense inter-host transfer", "serves no traffic and holds no workspace files" | CLO D5a text: active fleet-wide since the `git-data-cutover.yml mode=flip` run 42042079868 (2026-11-05T14:08Z; startup lines `enabled` from ~14:12Z; Doppler prd `true` read 2026-12-02); at least 6 (web-1, 14:28:35Z → 11-09 16:34:35Z) and at least 3 (web-2, 11-08 21:36:26Z → 11-09 20:46:52Z) measured pushes (the success marker is capped at one per 60 s); private net to the PA-36 store; `hel1`; Hetzner only; Art. 6(1)(b); no new recipient, no transfer; "This row's re-classification instruction fired on 2026-11-05 and was not applied until this marker." |
| PA-8 (e) (L193) | "a `cpx22`" ... "standby at serving-weight 0" | "Location unchanged." |
| PA-36 Status (~L790) | "Declared, not live" and "the store holds no repository" | CLO D5a/D16: rule met 2026-11-05; host exists (boot_complete 2026-10-31T07:31:03Z); flipped by run 42042079868; first measured write 2026-11-05T14:28:35Z (hash 511fee92); LIVE from that instant; data subjects: the owner and accounts 511fee92 and 7bfce131 (`<class>`); store repo count 3 at the 2026-11-29 GC, inferred to be those three; (e) re-run 2026-12-02: no transfer, no new recipient; (f), class (ii) LIA and the item-by-item (g) re-run: Issue A |
| PA-36 (g) cell opening (~L788) | "All items are **DRAFTED / NOT-YET-ACTIVE** unless marked otherwise" and "a host that does not exist" | CLO D23 text: "the store has been live since 2026-11-05T14:28:35Z. Each item's own marker governs. An unmarked item is unverified, not inactive. The item-by-item re-run is tracked in #<Issue A>." |
| PA-36 (g) items (13)/(17) | only if they state undated present-tense LUKS | CLO D3a: "active; luks_mounted=yes last read at boot 2026-10-31T07:31:03Z; no later boot row, so inferred unchanged" |
| Vendor mapping, Hetzner row (L460) | "serving-weight 0 that processes no personal data", the 2026-08-01 UPDATE's "serves no user traffic and stores no user data", and (deepen sweep) the 2026-09-15 marker's "PA-36 remains declared, not live, because its store holds no" (copy the full clause from the file) | "Not a new sub-processor; Chapter V not engaged." |
| PA-28 header (L590), PA-30 (g) (L651) | "soleur-web-2 unconfirmed" | CLO D20 Updated form (below) |

CLO D20 "unconfirmed" form: `[**Updated 2026-12-02 (#13173), as to "soleur-web-2 unconfirmed":** web-2 had no route to users before 2026-11-01T04:12Z and logged no request-driven row before 2026-11-08T14:38:32Z, so it served none of this window; determination unchanged; see the 2026-12 counsel review.<image sentence from 1.5, or " Image not read.">]` — also at `knowledge-base/legal/breach-register.md` (anchor ``` `soleur-web-2` is UNOBSERVED and unconfirmed ```, backticks kept), `knowledge-base/legal/legitimate-interest-assessments/2026-07-07-beta-crm-lia.md` and `.../2026-06-15-outbound-email-authority-lia.md` (their own "soleur-web-2" unconfirmed sentences, verbatim).

`knowledge-base/legal/compliance-posture.md`: Vendor DPA Status Hetzner row (as-to "never pooled", "not routed any personal data"); Active Items TS-1/T-1 rows at the "not a statement about web-2 today, which is plaintext-but-empty and holds no personal data" / "held at serving weight 0 by the anti-pooling gate" / "not routed any personal data" anchors (use these long anchors: the bare "holds no personal data" also matches an unrelated DSAR row at L49), tail "The items were OPEN when web-2 served; enforcement had shipped (PR #5893); status unchanged."; frontmatter `last_updated: 2026-12-02`; one `<!-- 2026-12-02: ... #13173 ... -->` comment line in the house style.

`knowledge-base/engineering/operations/post-mortems/2026-11-18-web-2-serve-roster-key-lease-id-mismatch-postmortem.md` (CLO D17): directly under the list item ending "No external users." (Customer Impact by role), insert an indented continuation line `  > **Corrected 2026-12-02 (#13173), as to "No external users" and "the owner's workspace":** hash 511fee92 (class <class>) had 5 rows on web-2 between 12:47:47 and 12:59:19, including a fail-closed git-data write-deny. <"The art_33 determination is unchanged (see the 2026-12 counsel review)." — or, if 1.4 found a dropped message: "An Art. 33(5) documentation row was added (breach register, 2026-12-02)."> ` The two-space indent keeps the list intact.

**breach-register §Excluded records, 8189 row (deepen sweep; covered by property P6 / CLO D5a).** Its reason cell says "the git-data store holds no repository". Append inside that cell: `[Updated 2026-12-02 (#13173), as to "the git-data store holds no repository": the store has held repositories since 2026-11-05T14:28:35Z (see the PA-36 Status marker of 2026-12-02 (#13173)); this row's disposition is unchanged, because it records the 8189 audit's determination at its date.]` The Phase 3 CLO spawn confirms the wording. The File column stays byte-identical, so check (d) parity is unaffected.

**Public data-protection disclosure (CLO D18, unconditional).** Make the Hetzner-row sentence containing "the single user-serving host" host-count-agnostic in `docs/legal/data-protection-disclosure.md` and its mirror `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`, with wording the Phase 3 CLO spawn drafts; bump that page's Last Updated (hero + body) in lockstep with a dated "Previous:" chain entry; re-pin its SHA in `apps/web-platform/lib/legal/legal-doc-shas.ts`. The DPD's existing dated "Previous:" entries stay untouched.

**Lint waiver (CLO D19).** Check (d) of `scripts/lint-legal-registers.sh` asserts that the waiver set exists twice and agrees by path: the `NOT_TRANSCRIBED` array and the `## Excluded records` table of `knowledge-base/legal/breach-register.md` (parity compares the File column only). Add both: (1) the array entry `knowledge-base/legal/audits/2026-12-counsel-review-13173.md | Art. 4(12) determination: no personal data breach; no register row (CLO ruling 2026-12-02, #13173)`; (2) a new table row with the same path and reason, inserted after the last existing row; (3) an append-only count marker after the table intro's "All **thirty** rows" sentence, `[Updated 2026-12-02 (#13173), as to "thirty": thirty-one rows; the 2026-12 counsel review of #13173 added.]` (the lint read `waived=30` on 2026-12-02; restate from the live count at work time). If 1.4 found a dropped message, instead index the audit in `breach-register.md`'s canonical-source column with an Art. 33(5) documentation-only row, and add no waiver row in either copy.

**C4 + ADR (CTO C1).** In `knowledge-base/engineering/architecture/diagrams/model.c4`, description text only: `gitDataStore` (~L429) "the store is EMPTY until the LUKS cutover (#5274) flips `GIT_DATA_STORE_ENABLED` (every write path is gated on that flag, #6976)" → "LIVE since 2026-11-05, when the LUKS cutover flip (git-data-cutover.yml mode=flip, run 42042079868) set `GIT_DATA_STORE_ENABLED=true` (every write path is gated on that flag, #6976); #5274 stays open for the GA soak and the plaintext wipe"; ~L971 "The target host is born (ADR-149); its store is empty until the LUKS cutover (#5274)" → "The host is born (ADR-149); its store is live since the 2026-11-05 LUKS cutover flip (#5274)"; ~L1112 "(TARGET state — the host is born but the store is empty until the LUKS cutover, #5274)" → "(live since the 2026-11-05 LUKS cutover flip, #5274)". Then `bash scripts/regenerate-c4-model.sh` and commit `model.likec4.json`. Append a dated "Addendum — 2026-12-02 (#13173)" to `knowledge-base/engineering/architecture/decisions/ADR-239-git-data-serves-from-luks-at-birth.md` with the CTO C1 paragraph (flip run 42042079868 at 14:08Z, its proven preconditions, first non-owner write at 14:28Z, A.11 hand-set residual not applicable, #5274 open only for the soak and the wipe).

### Phase 3 — The re-evaluation record (one CLO spawn)

Spawn `soleur:legal:clo` once (Task) with: the Phase 1 results (classes only), the diff so far, `decision-challenges.md` (all rulings incl. the D5a deferral to Issue A as already-ruled, so the ship gate does not re-open it), and the CPO notes. It (a) confirms the `<class>` slots and the D13/D15/D22 branch outcomes, (b) drafts the DPD sentence and finalises marker wording, (c) writes `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`. Any changed ruling becomes a new `decision-challenges.md` row.

Audit frontmatter: `title`, `type: counsel-review`, `date: 2026-12-02`, `issue: 13173`, `pr: 13348`, `re_evaluates: knowledge-base/legal/audits/2026-07-counsel-review-6459.md`, `status: "DRAFT — pending ship Counsel-Review CLO attestation"`, `brand_survival_threshold: single-user incident`, `re_evaluation_triggers` (CLO D8a/D22: every web-2 weight>0 dispatch incl. owner-authorized; first non-owner user id seen on web-2 — FIRED 2026-11-18 if 511fee92 classifies external; any non-EU or non-Hetzner endpoint; volume 107059048 destroyed or reattached outside `hel1`; first non-owner repository written to the PA-36 store — FIRED 2026-11-05 under the same condition; `GIT_DATA_STORE_ENABLED` turned off while the store holds repositories; any request-driven row on web-2 at weight 0 found by the post-`ga-overlay` sweep). Body: which 6459 limbs fired and when (replication/GA 2026-11-05 via run 42042079868; pool 2026-11-08; LUKS-before-data did not fire — M1/#9372; basis/recipient did not fire); the windows and data categories; rulings D1-D4, D3a/D3b, D4a, D5a, D6, D9, D14, D15, D18, D22; the (e) re-run; the counsel questions (CLO D15 four, plus the Issue D erasure question if any); the classification result (classes only); "no public retention-bullet change" with the reason if Phase 4 does not run.

The ship gate (`plugins/soleur/skills/ship/references/counsel-review-clo-attestation.md`) then attests this same file: brief it to append an attestation section and set `status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1; takes effect on the merge of PR #13348)` without rewriting the re-evaluation body.

### Phase 4 — Privacy Policy / GDPR Policy retention bullets (conditional, CLO D15)

Only if 1.2 finds (g)(3) open OR 1.3 finds the retention/erasure bullets do not cover the store copy: correct those bullets so they state the store copy's retention and erasure as it actually works (wording drafted by the CLO in Phase 3), in `docs/legal/privacy-policy.md`, `docs/legal/gdpr-policy.md` and both mirrors, with Last Updated lockstep and SHA re-pins. Otherwise the audit records "no retention-bullet change" with the 1.2/1.3 reason (AC4 checks for one or the other).

### Phase 5 — Runbook condition and follow-through

5.1 `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md` (CLO D10/D18/D23): in "## Fresh create on the Soleur account (2026-11-29, #12983)", rewrite the "Legal hold" bullet to record its release by the merge of the #13173 PR (name the audit) and say the post-`ga-overlay` register sweep is now a legal step: any request-driven row on web-2 is an Art. 30 fact to record. Update that sweep's "7 on 2026-11-29" count note so the new markers quoting "no DNS or load-balancer route" are not miscounted (count only text outside `[Superseded …]` / `[Updated …]` markers). In the "### Before dispatching `mode=serve`" area add the standing condition for EVERY web-2 weight>0 dispatch, owner-authorized included: (a) a CLO pre-dispatch re-evaluation filed as `knowledge-base/legal/audits/<YYYY-MM-DD>-clo-predispatch-<issue>.md`; (b) external counsel has answered the D15 questions, or the owner's decline is recorded in that file's frontmatter (`external_counsel: declined-by-owner <date>`, quoting the owner's own typed message) and in a compliance-posture Active Items row. Add a one-line pointer to this condition at "Serving web-2 stays with #12986 ..." and in `knowledge-base/engineering/operations/runbooks/web-host-replace.md` where it says when `mode=serve` may run (~L276).
5.2 `gh issue edit 12986 --add-blocked-by <Issue B>` (if not done in 1.7). Comment on #12910 (CLO D17): the 11-18 self-stopped turn's workspace hash is `511fee92` (class from 1.1), not the owner's; link the audit. Run the AC7 regex on the comment body first.
5.3 Counsel engagement is an operator money decision (row D9a). `soleur:ship` renders it into the PR body and the action-required issue; Issue B links that issue. Nothing in this PR waits on it.

## Files to Edit

- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/breach-register.md`
- `knowledge-base/legal/legitimate-interest-assessments/2026-07-07-beta-crm-lia.md`
- `knowledge-base/legal/legitimate-interest-assessments/2026-06-15-outbound-email-authority-lia.md`
- `knowledge-base/engineering/operations/post-mortems/2026-11-18-web-2-serve-roster-key-lease-id-mismatch-postmortem.md`
- `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`
- `knowledge-base/engineering/operations/runbooks/web-host-replace.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated)
- `knowledge-base/engineering/architecture/decisions/ADR-239-git-data-serves-from-luks-at-birth.md`
- `docs/legal/data-protection-disclosure.md`, `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `scripts/lint-legal-registers.sh`
- `knowledge-base/project/specs/feat-one-shot-13173-web2-november-serving-register/decision-challenges.md`
- Conditional (Phase 4): `docs/legal/privacy-policy.md`, `docs/legal/gdpr-policy.md` and their mirrors under `plugins/soleur/docs/pages/legal/`

## Files to Create

- `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`
- `knowledge-base/project/specs/feat-one-shot-13173-web2-november-serving-register/tasks.md` (plan pipeline)

## Non-Goals

- Editing `knowledge-base/legal/audits/2026-07-counsel-review-6459.md` or any other dated audit (issue: "leave the dated audits alone").
- Any production change: no dispatch, no Terraform, no weight change, no volume probe or erasure (no erasure owed for owner data, CLO D3b; an erasure gap, if found, goes to Issue D).
- ADR-068/ADR-143/ADR-263 edits: their dated addenda are true at their dates (CTO C1 keeps ADR-068 as is).
- Building the trigger event-binding mechanism (Issue C).
- Restructuring the register's marker-in-cell format (DHH P2; not asked, no property needs it).

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` bodies were checked against every Files-to-Edit/Create path (2026-12-02): no matches.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Rewrite the stale sentences in place | Breaks the register's append-only convention; the history was true at its dates |
| Correct only web-2 cells (issue's literal scope) | Leaves PA-2/PA-36 and C4 saying the store is not live since 2026-11-05 (#7349 half-applied class); CLO D5a and CTO C1 ruled it in scope |
| Record the re-evaluation in the July audit | Excluded by the issue; ship's gate writes `<YYYY-MM>-counsel-review-<issue>.md`, so one new file serves both |
| Treat the unresolved hashes as owner without reading | Contradicted by M6; CLO D13 requires the minimised read or fail-closed "external" |
| Block this merge on external counsel | CLO D18: the pool at weight 0 adds no recipient, transfer or data category; counsel gates #12986 |
| C4 fix in a separate PR | CTO C1: main would contradict itself; the change is small |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing in the product changes; the failure is a register that still misstates where a user's conversation and repository copy were processed, which a data-subject access request or a regulator inquiry would surface as an inaccurate Art. 30 record, or a public disclosure that says "single user-serving host" while a second host can serve.
- **If this leaks, the user's data is exposed via:** the committed records or GitHub text, if Phase 1.1 output (an account id, email or name) were written into a legal file, the audit, a commit, an issue or a comment. The minimisation rule (hash prefix + class + month only) and AC7 close that vector.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** ruled by the CLO agent (row D12) — one user's data on a host the records said held none is enough for brand damage, and the next flip can route arms-length users.

CPO sign-off: obtained at plan time (2026-12-02, SIGN-OFF with three non-blocking notes, folded into the DPD fix, Issue B and the audit's residual-data section). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

The change adds no route, server function, workflow or infrastructure. Its only non-Markdown edits are a waiver row in a blocking CI lint and a SHA-pin constant guarded by two vitest suites, so the observable surface is those gates.

```yaml
liveness_signal:
  what: "lint-legal-registers check (c)/(d) and the legal-doc SHA guard tests, run in CI on every PR touching knowledge-base/legal/ or docs/legal/"
  cadence: per-PR (CI)
  alert_target: "red required check on the PR (pr-quality-guards / web-platform test jobs)"
  configured_in: scripts/lint-legal-registers.sh; apps/web-platform/test/legal-doc-shas-guard.test.ts
error_reporting:
  destination: "GitHub Actions check annotations on the PR; no runtime Sentry surface (no runtime code changes)"
  fail_loud: "lint prints 'N failed' and exits non-zero; vitest prints the mismatched SHA and the doc path"
failure_modes:
  - mode: "new audit names Art. 33 without a breach-register index row or a NOT_TRANSCRIBED waiver"
    detection: "lint-legal-registers check (c) exits non-zero in CI"
    alert_route: "red required check blocks merge"
  - mode: "DPD edited without a re-pinned SHA or Last Updated lockstep"
    detection: "legal-doc-shas-guard.test.ts and legal-doc-consistency.test.ts fail in CI"
    alert_route: "red required check blocks merge"
  - mode: "model.c4 edited without regenerating model.likec4.json"
    detection: "c4-model-freshness.test.sh byte-diff fails in CI"
    alert_route: "red required check blocks merge"
logs:
  where: "GitHub Actions run logs for the PR"
  retention: "GitHub Actions default log retention (90 days)"
discoverability_test:
  command: bash scripts/lint-legal-registers.sh
  expected_output: "waiver-parity=ok"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-239 with a dated addendum (CTO C1) recording that the store flip ran on 2026-11-05 through `git-data-cutover.yml mode=flip` (run 42042079868) with its preconditions proven, and that #5274 stays open only for the GA soak and the plaintext wipe. No new ADR: the plan records an event, it does not decide one.

### C4 views

`model.c4` description text only (three `gitDataStore` / git-data host descriptions, Phase 2), regenerate `model.likec4.json`. All three model files were considered by the CTO; no element, relationship or `views.c4` include changes, because the git-data host, its store, web-1/web-2 and their relationships are already modeled; only the descriptions' "empty / TARGET" tense is false. Tests: `plugins/soleur/test/c4-model-freshness.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`, `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`.

### Sequencing

None: the event is past.

## Domain Review

**Domains relevant:** Legal, Product, Engineering

### Legal

**Status:** reviewed
**Assessment:** The CLO agent ruled D1-D23 across four consultations (initial brief, after M1-M5, after M6, after plan review): no Chapter V change, same Art. 6 bases, LUKS discharged by M1, no Art. 33 breach, PA-2/PA-36 live since 2026-11-05 and in scope, a new audit file, the DPD sentence fixed now, Privacy/GDPR retention bullets conditional on (g)(3), external counsel advised now (if any hash is external) and gating #12986 but not this merge (superseded by D31: not advised now; advised before the first arms-length account's data reaches web-2 or the store), three or four follow-up issues, a post-mortem appendix, and a lint waiver. Phase 2.7 gdpr-gate: trigger (b) fires (single-user incident); the CLO agent, which the gate names as its authority, ruled at plan time; the heuristic gate runs at `soleur:work` Phase 2 exit.

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings C1-C3: the C4 description fix and the ADR-239 addendum go in this PR; the store flip followed the cutover procedure (run 42042079868), so no defect issue; no code reads the register's PA-36/PA-2 state, so nothing breaks when it says LIVE.

### Product/UX Gate

**Tier:** none (no UI surface; no file in Files to Edit/Create matches the UI-surface term list)
**Decision:** reviewed — CPO plan-time sign-off for the single-user-incident threshold
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** not needed (no UI surface)

#### Findings

CPO SIGN-OFF. Notes folded in: (1) the DPD "single user-serving host" sentence (now fixed in this PR, CLO D18); (2) "no session or history loss across hosts" as a product requirement before a non-owner-routable dispatch (Issue B); (3) the residual-data stance stated in the audit (D3b).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Measure the November serving intervals and which data reached web-2." [issue #13173] | Research Insights (M1-M7) + Phase 1 | mapped |
| 2 | "Correct the cells in place with dated markers, in both files (leave the dated audits alone)." [issue #13173] | Phase 2 register + posture tables; Non-Goals; AC1-AC3 | mapped |
| 3 | "File the CLO re-evaluation of that trigger (transfer, Art. 6, Art. 32 including the web-2 LUKS evidence, #13159)" [issue #13173] | Phase 3 audit; rows D1-D4 | mapped |
| 4 | "decide whether external counsel is needed before the weight>0 flip (#12986)" [issue #13173] | rows D9/D15/D18; Phase 5.1 condition; Issue B; D9a | mapped |
| 5 | "spawn soleur:legal:clo to rule" [brief] | CLO consulted four times at plan time; one Phase 3 spawn | mapped |
| 6 | "self-pull from GitHub run logs, Better Stack, Sentry; never ask the operator to fetch" [brief] | Research Insights sources; Phase 1 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `article-30-register.md`, `compliance-posture.md` edits | asks 2 | asked |
| `audits/2026-12-counsel-review-13173.md` | asks 3-4 | asked |
| Phase 1.1 minimised account read | asks 1 ("which data reached web-2") | asked |
| PA-36 Status / (g) opening + PA-2 replication markers | — | inferred — justification: CLO D5a/D23; the same 6459 trigger fired on 2026-11-05 in the same cells (property P6) |
| `breach-register.md`, two LIA files | — | inferred — justification: CLO D20; the markers close the web-2 limb the PA-36 rule left open |
| post-mortem appendix | — | inferred — justification: CLO D17; the register relies on its "No external users" finding, which M6 appeared to contradict; the #12983 re-ruling, comment 7342716040 confirms it (511fee92 is an owner-controlled alias), so the appended line is a dated verification (D36) |
| runbook edits (Phase 5.1) | "Why now: the runbook ... holds the ga-overlay dispatch until this has merged" [issue] | asked |
| DPD sentence + mirror + SHA pin | — | inferred — justification: CLO D18; weight 0 is not a wall, so "single user-serving host" turns false on the first failover after the pool returns |
| `scripts/lint-legal-registers.sh` waiver | — | inferred — justification: CLO D19; the blocking lint check (c) fails on any audit naming Art. 33 without an index row or waiver |
| `model.c4`, `model.likec4.json`, ADR-239 addendum | — | inferred — justification: CTO C1; the C4 model would contradict the corrected register (P6), and the freshness test byte-diffs the JSON |
| Phase 4 Privacy/GDPR Policy (conditional) | — | inferred — justification: CLO D15; Art. 13(2)(a) accuracy now that every user's workspace is copied to the store |
| Issues A-D; #12910 comment; #12986 blocked-by | asks 4 (Issue B) | asked (B); inferred — justification for A, C, D: CLO D5a/D11/D22; a deferral without a tracking issue is invisible (`wg-when-deferring-a-capability-create-a`) |
| `decision-challenges.md` | "Persist every decision as a row ..." [brief] | asked |

### Split Assessment

- Subsystems touched: 5 — `knowledge-base`, `docs`, `plugins/soleur`, `apps/web-platform`, `scripts`
- Planned files: 17 unconditional + 4 conditional = 21 | Estimated changed lines: ~120 (single-line cells; one changed line per marker, ~40 for the audit header, ~15 C4/ADR, plus the regenerated JSON)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the root count is over threshold only because a public legal edit carries its mirror (`plugins/soleur`) and SHA pin (`apps/web-platform`) by contract, the new audit needs its lint waiver (`scripts`) to pass the blocking lint, and the CTO ruled the C4 fix must not ship apart from the register (C1). Splitting any of these leaves main contradicting itself or red.

## Acceptance Criteria

All diffs below are against `BASE=$(git merge-base origin/main HEAD)` (after a fresh `git fetch origin main`), never the moving `origin/main` tip.

- [x] **AC1 — markers present, one per anchor.** For each planned `(file, anchor)` pair in the Phase 2 tables, the file contains `as to "<anchor>` (or the anchor quoted inside the marker's as-to list) on a line that also contains `2026-12-02 (#13173)`, counted once per planned anchor, not once per line (python over the files). QA 2026-12-02: verified by the pattern review seat (34/36 anchors verbatim; the 2 emphasis anchors fixed in b300b684d8).
- [x] **AC2 — append-only.** For every changed legal/post-mortem file (register, posture, breach register, both LIAs, post-mortem), whole-file `difflib.SequenceMatcher(None, git show $BASE:<f>, <f>).get_opcodes()` has no `delete` or `replace` opcode, except the posture's `last_updated:` value. QA 2026-12-02: verified by the pattern and git-history seats (word diff, no original text removed from dated records).
- [x] **AC3 — dated audits untouched.** `git diff --name-status $BASE -- knowledge-base/legal/audits/` prints exactly `A	knowledge-base/legal/audits/2026-12-counsel-review-13173.md`. QA 2026-12-02: `git diff --name-status` shows only `A .../2026-12-counsel-review-13173.md`.
- [x] **AC4 — audit shape.** Frontmatter has `type: counsel-review`, `issue: 13173`, `re_evaluates: knowledge-base/legal/audits/2026-07-counsel-review-6459.md`, `brand_survival_threshold: single-user incident`, a `status:` starting `DRAFT` (before ship) or `SIGNED-OFF` (after ship's gate), and `re_evaluation_triggers` naming "weight>0", "non-owner", "107059048" and "GIT_DATA_STORE_ENABLED". Body names `2026-11-08T14:38:32Z`, `2026-11-18T12:44:04Z`, `42042079868`, the counsel ruling, and either the Phase 4 change or the sentence recording "no retention-bullet change" with its reason. QA 2026-12-02: all keys present; status starts DRAFT. Amended by D36/#12983 re-ruling: the "non-owner" trigger is now worded "arms-length" (7 hits).
- [x] **AC5 — runbook.** The gaplessness runbook's "Legal hold" bullet records its release by #13173; a standing condition names a per-dispatch `clo-predispatch` audit, counsel or a recorded owner decline, and "owner-authorized" dispatches; `web-host-replace.md` carries the pointer. QA 2026-12-02: present; the condition now has its own heading and (a)/(b)/(c) per D31; pointers in web-host-replace.md and fresh-host-bootstrap-recovery.md.
- [x] **AC6 — gates green.** `bash scripts/lint-legal-registers.sh` exits 0; `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass; from `apps/web-platform`, `./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` passes (verify the runner path with `ls` first). QA 2026-12-02: lint-legal-registers 0, c4-model-freshness 0, c4-count-parity 0, legal-doc-consistency 37/37, check-tc-document-sha 0, mirror-drift 0. Remaining vitest files: CI is the gate (ci-is-the-gate).
- [x] **AC7 — no identifiers leaked.** `git diff $BASE -U0 | grep '^+' | grep -E -c '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]{2,}'` prints `0`. The same regex run on each issue body and the #12910 comment before posting prints `0`. No added line contains the owner's or founder's raw id prefix (compare in memory against the Doppler values, print only the count, expect `0`). QA 2026-12-02: 0 UUIDs. Email hits are role addresses only (legal@, notifications@, ops@) on rewritten Last Updated lines; all already on main (93/5/12 occurrences). No personal identifier.
- [x] **AC8 — follow-through.** Issues A, B, C (and D if found) exist with `Ref #13173`; `gh issue view 12986 --json blockedBy --jq '.blockedBy[].number'` includes B; #12910 carries the correction comment. QA 2026-12-02: #13350, #13351, #13352, plus review follow-ups #13364, #13365, #13366; #12986 blocked by #13351 and #13364; #12910 correction posted.
- [x] **AC9 — post-mortem.** The post-mortem diff is one added line, indented two spaces, directly after the line ending "No external users."; every other byte is unchanged. QA 2026-12-02: one added line (1 insertion); text rewritten per the #12983 re-ruling ("Verified 2026-12-02 (#13173)": 511fee92 is an owner alias, "No external users" stands).
- [x] **AC10 — posture metadata.** `compliance-posture.md` frontmatter reads `last_updated: 2026-12-02` (or the actual work day) and one new `<!-- 2026-12-02: ... #13173 ... -->` line exists. QA 2026-12-02: `last_updated: 2026-12-02` and the `<!-- 2026-12-02: #13173 ... -->` line present.
- [x] **AC11 — decision table.** `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`, run from the worktree root, prints `[PASS]`. QA 2026-12-02: technical-ruling-gate [PASS], 46 rows examined.
- [x] **AC12 — no unfilled slots.** `git diff $BASE -U0 | grep '^+' | grep -c -E '<class>|<Issue [A-D]>|<issue>|<N>|<image'` prints `0`. QA 2026-12-02: 0 unfilled slots.

## Test Scenarios

Docs-only change; the ACs are the tests. AC2's char-diff was measured working on the register's 19-40k-char lines (pure insertion yields only `equal`/`insert` opcodes in ~0.2 s, Kieran review).

## Dependencies & Risks

- **Phase 1.1 reads production user records (read-only).** Risk: an identifier lands in the transcript, a file or GitHub text. Mitigation: the CLO minimisation rule; email never selected into output; AC7 on the diff and on every posted body.
- **Long-line tooling.** `grep -E '.{0,N}X.{0,N}'` hung >120 s on the 46k-char public-page lines this session; use `grep -F -n | cut -d: -f1` and python slicing; edit cells by python insertion after the exact anchor.
- **Concurrent register edits on main.** Rebase before ship; ACs diff against the merge base.
- **Ship-gate double authoring.** Phase 3 writes the audit as DRAFT; ship's CLO appends the attestation and flips the status, briefed with the already-ruled rows so it does not re-open the D5a deferral.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- Markers quote their anchor verbatim from the file. Several anchors contain a hyphenated "out ... of ... band" adjective that this repo's plan-write guard rejects in plan text, so this plan quotes tails; the work phase copies the full anchor from the file.
- The 2026-11-18 post-mortem's "No external users" stands: 511fee92 is an owner-controlled alias (D36, #12983 re-ruling, comment 7342716040).
- The `git_data_replication_success` marker is capped at one per 60 s per process: write "at least N pushes".
- The waiver set has two copies (`NOT_TRANSCRIBED` array and breach-register `## Excluded records`); lint check (d) fails if only one is edited. A marker inside an existing row's reason cell is safe: parity reads the File column only.
- Status-flip sweep (`plan-sharp-edges.md`, #9094 learning): the deepen pass re-grepped `knowledge-base/legal/` for present-tense "store not live / holds no repository / NOT-YET-ACTIVE" claims and found three the first draft missed (register L64/L84 (g)(14) cross-reference, L460's 2026-09-15 marker, breach-register 8189 row). Re-run that grep at work time before Phase 3: `grep -noiE '.{0,60}(git-data store|repository store|PA-36).{0,40}(not live|NOT-YET-ACTIVE|is empty|holds no repositor|declared, not live)' knowledge-base/legal/*.md knowledge-base/legal/legitimate-interest-assessments/*.md | cut -c1-200`; every hit outside `[Superseded …]`/`[Updated …]` markers needs a marker or a written reason.
