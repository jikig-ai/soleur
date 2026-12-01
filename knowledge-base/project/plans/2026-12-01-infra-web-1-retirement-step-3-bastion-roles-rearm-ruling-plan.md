---
title: "docs(infra): measure the bastion rehearsal's red rate and re-rule the recovery arm (ADR-327, web-1 retirement step 3)"
type: docs
date: 2026-12-01
slug: infra-web-1-retirement-step-3-bastion-roles-rearm-ruling
branch: feat-one-shot-12867-bastion-roles-rearm-ruling
issue: 12867
refs: [12867, 9421]
lane: cross-domain
priority: p3
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# docs(infra): measure the bastion rehearsal's red rate and re-rule the recovery arm (ADR-327, step 3)

## Overview

Issue 12867 (Ref #9421) moves the ssh jump, the registry hostname, the tunnel connector and the CI key target to
`soleur-bastion`. Five preconditions do not hold, so no dialer may merge. ADR-327 (2026-11-30) asks this plan for two
things first: a measured rate for `bastion-boot-rehearsal` reds, and a new ruling on the recovery arm
(`expected_bastion_server_id=none`) together with replace downtime.

Both are done in this plan. The CTO ruled that one docs-only PR carries them: an ADR-327 addendum, plus issue records.
The PR changes no workflow, Terraform, test or runbook. It says `Ref #12867` and `Ref #9421`, with no closing keyword,
and both issues stay open.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-01. **Agents:** CTO (rulings, five rounds), CPO, correctness (kieran), code-simplicity, architecture-strategist,
spec-flow, learnings. Other review agents were not run: the diff is one ADR section. `functional-discovery` was not run (no code).
The sharp-edges catalogue was searched, not read whole.

1. Two of the five reds are measured false reds (mutation row M2); the first rationale for keeping the arm was withdrawn for them.
2. The primary interval changed from a day bootstrap (0 to 5.5%) to Wilson at effective n (1.0 to 8.3%).
3. Opening sshd on the bastion is the first dialer, so it is its own PR (B) with its own replace.

## Research Insights

### Premise Validation (read 2026-12-01)

- #12867, #9421, #12008, #13113, #13157, #13116, #13117, #12879, #12880, #12931 and #8124 are all open. PRs 13154 and
  13239 are open drafts; PR 13154 reads `CONFLICTING/DIRTY`. The open PRs that name #12867 are 13154 and this branch's
  own draft 13252; merged PR 13189 names it too.
- **Already done:** "web_hosts role-field schema with one-holder validation". `variable "web_hosts"` in
  `apps/web-platform/infra/variables.tf` holds `jump` and `tunnel_connector`, each with an exactly-one validation.
- **Stale wording:** the tunnel connector is on web-2, not web-1. `jump` is web-1.
- **Design gap:** the bastion is `hcloud_server.bastion`, outside `var.web_hosts`, so "roles are `var.web_hosts` fields"
  cannot express a bastion holder. Ruling F settles the shape.
- **Way back:** "web-1 stays reachable" holds for the jump only, while the connector is not on the bastion. `ssh.` also
  carries web-1's SSH provisioners, not only CI.
- **Baseline reproduced:** 72 concluded jobs and 3 red in 2026-11-28 to 2026-11-30 15:37Z.

### Property List

1. A reader of ADR-327 can see the measured red rate, how it was counted, and what it does not show.
2. The recovery arm and replace downtime have one binding ruling, with the conditions that reopen it.
3. The next dialer PR's author finds its obligations in one place, grouped by PR.

### Cut List

- Role-field schema: already on `main`. Narrow exit: ruled against (C). Runbook edit: the act does not change, and PR
  13154 inserts its section there (A). A committed measurement script, a monitor or a scheduled re-read: one query, read again at the jump PR.

### Measurement

**Query** (read-only; cutoff 2026-12-01T08:18:31Z; the job's whole history):

```bash
gh api --paginate "repos/jikig-ai/soleur/actions/workflows/infra-validation.yml/runs?per_page=100&created=2026-11-20..2026-12-01T08:18:31Z" --jq '.workflow_runs[].id' |
  while read -r id; do
    gh api --paginate "repos/jikig-ai/soleur/actions/runs/$id/jobs?filter=all&per_page=100" \
      --jq '.jobs[] | select(.name | test("bastion-boot-rehearsal")) | [.run_id,.id,.run_attempt,.conclusion,.started_at,.completed_at,.head_sha] | @tsv'
  done
# then, for each success or failure: the suite's last `bastion-runcmd-rehearsal: (PASS|FAIL|SKIP)` line in
gh api --allow-escape-sequences "repos/jikig-ai/soleur/actions/jobs/<job_id>/logs"
```

**Counting.** Jobs, not runs. 275 runs gave 213 job rows. A re-run copies an untouched job into the new attempt, so rows
are deduplicated on `(run_id, started_at)`. That leaves 174 executions that concluded, 33 cancelled (longest 237 s, so
none is the 18-minute timeout) and 2 skipped. The first is 2026-11-20T12:14Z, on the branch of #12995, which merged
2026-11-25T14:35Z. An independent recompute from the raw captures matched.

| Reading | Red | Rate | 95% interval |
| --- | --- | --- | --- |
| **As a dispatch grades it** (FAIL or SKIP), all history | 5 of 174 | 2.9% | **1.0 to 8.3%** (Wilson at effective n of about 100); plain Wilson 1.2 to 6.6% |
| Same, only executions on today's template blob | 5 of 148 | 3.4% | — |
| Job conclusion only, all history | 4 of 174 | 2.3% | 0.9 to 5.8% |
| Baseline window, job conclusion / as a dispatch grades it | 3 / 4 of 72 | 4.2% / 5.6% | — / 2.2 to 13.4% |
| Before the baseline / after it, to the cutoff | 1 of 41 / 0 of 61 | 2.4% / 0% | — / 0 to 5.9% |
| Push runs on `main` | 0 of 9 | 0% | 0 to 30% |
| Runs in a real dispatch | none yet | — | — |

The fifth red is a green job. A suite SKIP exits 0 on `pull_request` and `push` and fails on a dispatch
(`BRH_SKIP_ON_GATE_EVENT`), so a count of job conclusions misses it.

**The reds, each read from its log.** All five ran today's template and `bastion-egress.sh` blobs (`ffb1e6fa7b`, `adc3ee0791`).

| When | Job | Verdict | Class | False red? |
| --- | --- | --- | --- | --- |
| 2026-11-26 10:32Z | 139848520337 | FAIL | Fixture image build: `apt install` attempt timed out at 60 s | Not known: no template boot ran |
| 2026-11-30 12:51Z | 141861473795 | FAIL | Fixture image build: connection timeouts to the archive, port 80 | Not known |
| 2026-11-30 13:01Z | 141867079170 | FAIL | The same | Not known |
| 2026-11-30 14:43Z | 141929937516 | FAIL | Row M2 only (`BRH_BOOT_CAP`) | **Yes** |
| 2026-11-30 14:56Z | 141937973390 | SKIP (green job) | Row M2 only | **Yes** |

**M2 is a mutation row.** It removes `preserve_sources_list`, so apt uses `http://` and an unavailable suite, and the row
requires that boot to die at apt. The archive's plain-http answer hung, so M2 hit the cap before it died. In both jobs
every row that boots the real template (B1, B2 with its reboot, B1-C) reached `fresh_boot_ready` over https. The first
archive probe read 200 in both. So two reds are measured false reds, three are indeterminate, and none is a true red:
**false reds are 2 to 5 of 174** (a range of classes, not an interval). The zero true reds do not show the gate's
power: 25 of the 174 ran older blobs, one commit could not be fetched, and no faulty template is known to be among them.

**Clustering.** One isolated red (2026-11-26) and one episode (2026-11-30), on 2 of 10 days with executions. The episode is four consecutive executions: at least
2 h 11 min (first red start to last red end) and at most 3 h 47 min (last green's end, 11:28:17Z, to the next green's
start, 15:15:26Z). The design effect by day is 1.75. A day bootstrap gives 0 to 5.5%; it is dropped, since ten clusters
make a zero floor with five reds. Of 116 green executions followed by another within 30 minutes, 0 turned red.

**Reruns.** No red was re-run in place. The next execution on the same branch, from the red's end to its start: green for 3 of 5
(after 19, 30 and 156 minutes), red again for 2 of 5, both in the episode.

**Wall time of a PASS** (n=169): minimum 116 s, median 138 s, p95 208 s, maximum 318 s. **The birth** (run
46196464336): plan 7 s, apply 41 s, boot-verify 125 s. A destroy has never been timed.

**Censoring.** The 33 cancelled executions carry no verdict. 32 look superseded; the 33rd (139462120239) has no
later run on its branch for 100 minutes. A slow execution is more likely to be cancelled, so the true rate may be a little higher.

### CTO rulings

Ruled by CTO agent, 2026-12-01, amended the same day on review and log evidence. The text is in `decision-challenges.md`.

- **A (scope):** docs only. **B (rate of record):** 5 of 174 as a dispatch grades it, 1.0 to 8.3%, with 2 to 5 of 174 false.
- **C (recovery arm):** keep it, no bypass, four reopen conditions, and one named follow-up that fixes the fragile row.
- **D (replace downtime):** drain-then-replace, 30-minute bound on one replace, no second bastion.
- **E (grace):** two later PRs, target 480 s. **F (role shape):** `jump_holder` and `tunnel_connector_holders`, outside `var.web_hosts`; no code now.
- **G (issue):** #12867 stays open. Four later PRs (template A, host-edit B, jump, connector and registry) sit behind a partial order.

## Hypotheses

The network-outage checklist fires on keywords (`SSH`, `timeout`). This plan proposes no sshd, firewall or host fix; the
timeouts it describes are outbound fetches from GitHub runners to `archive.ubuntu.com`.

- L3 firewall allow-list: not verified and not relevant; no inbound path is involved.
- L3 DNS and routing: in 12:51Z and 13:01Z the names resolved and port-80 connects timed out on several archive addresses.
- L7 TLS or proxy: at 14:56Z the second probe, over https, connected and received 0 bytes in 15 s; https boots passed in that job.
- L7 application: no service hypothesis is made.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing at once, because the diff is prose and nothing dials the bastion.
A wrong ruling would appear later, as a management-plane outage with no way back. A fix to the app then could not be
deployed, so a user stays on a fault (a failed save, a stuck workspace) for longer.

**If this leaks, the user's [data / workflow / money] is exposed via:** no new path from this diff. The standing residual is
that **any member of the private network can open a connection to git-data port 22** (#12880). The bastion has been such
a member since its birth; its own output-drop nftables is what stops it today, and it holds no git-data key (ADR-220 D1a,
D1b). Authentication still applies; the forced commands bind the three git keys and not the root key. The jump PR adds
the egress row that gives it a route to port 22, so #12880 is re-decided at that PR's sign-off.

**Brand-survival threshold:** single-user incident. It is declared for the cutover this ruling binds. git-data is the
store for users' repositories, and one lost or exposed repository is one incident.

**CPO sign-off (2026-12-01):** CHANGES, with three mechanical text edits, all applied above and in Phase 1; no re-review
asked. #12880 for this PR: deferral kept, since this PR adds no consumer. No user-challenge.

## Implementation Phases

### Phase 1 — ADR-327 addendum

Append `## Addendum — 2026-12-01 (#12867, the recovery arm before the first dialer)` at the end of ADR-327. No earlier
line changes. Use content anchors, not line numbers. Four parts, as short as they can be:

1. **The rate of record.** 5 of 174 as a dispatch grades it, 2026-11-20 to 2026-12-01T08:18:31Z, 1.0 to 8.3% (Wilson at
   effective n of about 100; one episode and one isolated red); 2 measured false reds (row M2, every real-template row green in the same
   job), 3 indeterminate (fixture build), 0 true reds. Counted in jobs, deduplicated, on the suite's verdict line and not the job
   conclusion. "3 red of 72" counts job conclusions and omits the 14:56Z SKIP. 0 of 116 turned red within 30 min of a green. Sensitivity is unmeasured.
   The plan path, for the query and the tables.
2. **Recovery arm and replace downtime.**
   - *Recovery arm:* it stays, no bypass. The reasons: nothing dials the bastion today; a blocked recovery does not block
     dialers once D's drain exists; a plain `needs:` with no `if:` cannot be argued around. A red may block a recovery
     that would have booted. A named follow-up (its own PR and issue) makes M2 die without the live archive and moves the
     fixture build to https with wider apt budgets; every row keeps grading, since a green must mean the suite could go red.
   - *Reopen on any of:* (i) the rehearsal blocks a real recovery or replace for more than 4 h, from the first red rehearsal's end to
     the first green's (read by the session that dispatched it; written on #12867, or #9421 if #12867 is closed);
     (ii) the re-read is 10% or more gate-red or has an episode longer than 4 h (read by the author of each dialer PR's plan);
     (iii) a dialer PR is about to merge without the fallback (a criterion in each dialer PR's plan);
     (iv) before step 7, if the jump fallback is still web-1 (a comment on #12871). No automated observer exists.
   - *Episode:* a maximal run of consecutive gate-red executions with two or more reds, measured from the last green's end
     before it to the first green's start after it. On 2026-11-30 that is 3 h 47 min.
   - *A reopened exit starts from:* a credentialed zero-server read inside the approved apply job and zero in state, with the approval,
     the gate, the TOCTOU re-read and boot-verify unchanged; never bound to the typed input alone; its own PR.
   - *Replace downtime:* drain-then-replace. 30 min runs from the start of the destroy to one replace's boot-verify verdict. Missing
     it, or a not-ready verdict, means only that the dialers stay on the fallback; recovery rehearsals, approvals and archive
     waits are outside it. Blue-green is rejected, which ends the 2026-11-28 choice. The push-apply SSH stage is graded by
     neither dispatch route's tie; it stays as it is until the jump PR.
3. **Role shape, grace, and the re-read.**
   - *Roles:* amends the Decision's "Roles are fields" bullet for the two roles the bastion takes. `jump_holder` is one
     string; `tunnel_connector_holders` is a set of one or two. A value is a `var.web_hosts` key or the reserved `bastion`,
     resolved through one local map; an unknown name fails the plan; no key may be `bastion`. No code now.
   - *Grace:* template PR A (refresh 5 min, max age 900 s, with #13157), then its replace reports ready and the monitor
     reads `up`, then a grace PR (1200 to 480 s) by the per-merge apply, read back live. The order keeps refresh below
     grace at every point. A rollback of the template puts grace back to 1200 first. 480 s is a target, not measured.
   - *Re-read:* run when PR B's plan is written (B is the first dialer); refreshed if more than 7 days old at B's merge; the jump and connector PRs do the same. The window is the
     shorter of 2026-12-01T08:18:31Z (or the M2 follow-up's merge) to now, and 60 days (job logs last 90). At least 14 days and 50 executions; if unmet,
     the PR waits. Nothing enforces it.
4. **Obligations, by PR.** A partial order; the arrows are the only ordering. Written as one short list per PR.
   - *Template PR A* (opens no access): #13157 and the refresh figures in one template and one replace. After: (#8124 resolved, or
     an owner-authorized bastion-only source) → A, and #13113's D5 → A. Then A's replace ready → the grace PR.
   - *Before host-edit PR B opens* (B is the first dialer): `main`'s web-platform deploy and latest push-apply green, SSH stage
     included. #13154 rebased, D3 in the `REPLACE-bastion@<sha>` form and D1b retired (owned by #13113) → merged → D1 → D2 → D3 → D4 → D5
     (`paused=false status=up`, `arming_pending` gone, #13113 closed). AC13 of #12879, before that merge or after D1, never between; a green D2
     pinning the live id satisfies it. #13154 → #13116's PR (its rotation act and re-arm after D5) → #13117. The grace PR. #12880 decided:
     its allowlist merges before the git-data replace of #12931's list (a), or a deferral is recorded. The M2 follow-up (if it has not landed, B's plan argues reopen condition (ii) instead) → the re-read with C's conditions checked.
   - *Host-edit PR B:* sshd unmask, the CI key's login, nft rows and `PermitOpen`, template only; its replace and boot-verify ready before
     the jump PR. User-Brand Impact names git-data port 22, and #12880 is confirmed at sign-off.
   - *A and B both:* treat root's egress as Cloudflare-wide; measure the rendered user_data against the 32,768-byte cap and state what is left (about 1.9 KB before #13154 and #13157).
   - *Jump PR:* the no-op role commit, then the flip. Every caller of `cf-tunnel-ssh-bridge` reaches web-1:22, web-2:22 and git-data:22 through
     whichever host holds the jump, each verified against its own committed key, on either holder, both rehearsed. web-1 keeps sshd, the CI
     key, its pinned host key, its private address and its git-data access. It amends ADR-220 D1a and D4 (D4: when git-data reaches
     OpenSSH 9.8, the exemption is 10.0.1.10 and 10.0.1.70; not set now, 9.6 may refuse the directive) and ADR-114 (2026-09-29). The user-facing check below. No merge while a run is in flight in the host group.
   - *Connector and registry PR, last:* a live second connector on a web host before and during any replace; amends ADR-114 I1 and its stale line "web-2 still runs no connector", the
     census in `scheduled-inngest-health.yml` and `verify-tunnel-ingress-origin.sh`; every connector host reaches all three origins.
   - *User-facing check, before, during and after the flip, no host login:* (a) `git_data_prd` up, a no-collateral check (web hosts feed it directly, so it does not
     cross the jump); (b) save: one connected-repo session that ends, then `scripts/followthroughs/git-data-replication-signal.sh` reads
     `MARKERS_PRESENT` (`NO_SESSIONS` is inconclusive); (c) read: zero Better Stack rows for `git-data replication push failed`,
     `git-data replication shed` and `ensure-workspace-repo silent fallback` with `op=git-data-overlay`, with runbook R3's control read in `git-data-luks-cutover-5274.md` (Sentry tags miss
     these, #8629); (d) one post-flip CI jump dial (ADR-220 D1a's banner proof). A failed read reverses the flip.
   - *Owner-only, each a typed go naming the exact command:* #13154's D1a, D2, D3 and D4, AC13's dispatch, each bastion or git-data replace, the out-of-band Logs source, each merge of B, the jump and the connector PR.

### Phase 2 — issue records (the agent runs all of these with `gh`, after the merge)

1. #12867: one comment (rate, the ruling in short form, the link) and one line in its "Preconditions" list naming the addendum and the re-read.
2. #12871: one comment: may not merge while the jump fallback is web-1; ruling C reopens.
3. #13113: one comment: D1b's evidence heading is gone from main; D3 needs the `@<sha>` form.
4. A new issue for the M2 follow-up (milestone "Post-MVP / Later", `Mandated-By: wg-when-deferring-a-capability-create-a`), linked from #12867.

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` (append)

## Files to Create

- None beyond this plan and the spec directory's `tasks.md` and `decision-challenges.md`.

## Open Code-Review Overlap

None (the open `code-review` issues were searched for `ADR-327` and `bastion-host.md`).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with the addendum above. No new ordinal. It ends the 2026-11-28 "blue-green or drain-then-replace" choice,
answers the 2026-11-30 "revisit", and amends one Decision bullet for two roles. ADR-114 and ADR-220 are amended by the
PRs that change them, not here. ADR-114's 2026-09-29 line "web-2 still runs no connector" is already stale; the connector PR owns it (ruled).

### C4 views

No C4 impact. `model.c4`, `views.c4` and `spec.c4` were read for this: the `bastion` container ("It has no role yet: nothing
dials it until step 3"), `github -> bastion`, `bastion -> sentry`, `github -> tunnel`, `hetzner -> gitDataStore`,
`github -> gitDataStore`. The diff adds no human actor, external system, data store or access edge, and falsifies none of
those descriptions. `bash plugins/soleur/test/c4-count-parity.test.sh` must stay green (AC5).

## Other gates

Infrastructure, Observability, Encryption Posture, Guard Contract and Task Design do not apply: the diff edits one ADR and no server, secret,
data store, connection, code file, guard or autonomous task. The re-read is stated as unenforced, so it is not a guard.
`soleur:gdpr-gate` was not run: the diff processes no personal data and touches no regulated surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "its plan must measure the bastion-boot-rehearsal false-red rate" | Measurement; Phase 1 part 1 | mapped |
| 2 | "re-rule the recovery arm (expected_bastion_server_id=none, no bypass today) together with replace downtime" | Phase 1 part 2 | mapped |
| 3 | "the plan must ask soleur:engineering:cto which part of this issue can land now in one PR with no dialer" | Ruling A | mapped |
| 4 | "revisit of replace downtime and of the 1200 s heartbeat grace" | Phase 1 parts 2 and 3 | mapped |
| 5 | "web_hosts role-field schema with one-holder validation and no behaviour change" | Cut List; Phase 1 part 3 | descoped — justification: already on main; the later shape is ruled |
| 6 | "name in User-Brand Impact that any member of the private network can reach git-data port 22 (issue 12880) and re-decide it at sign-off" | User-Brand Impact; Phase 1 part 4 | mapped |
| 7 | "add a user-facing check that git access and workspace saves keep working during the cutover" | Phase 1 part 4 | mapped |
| 8 | "move the ssh jump, registry, tunnel connector and CI key to the bastion" | — | descoped — justification: the brief itself says "No dialer, jump, tunnel-connector, registry or CI-key move may merge before all of them hold" |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| ADR-327 addendum | "the measurement and the binding re-ruling recorded in ADR-327 and the plan" | asked |
| Comments on #12867, #12871, #13113 | — | inferred — justification: the next session reads its preconditions from the issue, ruling C names #12871 as reopen condition (iv)'s only observer, and D3's stale form would make the owner's typed go wrong |
| New issue for the M2 follow-up | — | inferred — justification: ruling C names it as a separate PR, and a deferral without an issue is invisible |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 1 | Estimated changed lines: 120
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] AC1 ADR-327 ends with the addendum in four parts; `git diff origin/main -- <ADR-327>` shows additions only.
- [ ] AC2 The addendum states 5 of 174, 1.0 to 8.3%, 2 to 5 false, the cutoff, "job conclusion" versus "as a dispatch grades it", and that sensitivity is unmeasured.
- [ ] AC3 The addendum says the recovery arm stays with no bypass, gives the four reopen conditions with who reads each, and the 30-minute bound with what it excludes.
- [ ] AC4 `git diff --name-only origin/main...HEAD` lists only ADR-327 and this plan, its `tasks.md`, `decision-challenges.md` and `session-state.md`, or their archived paths.
- [ ] AC5 `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/check-adr-ordinals.sh`, `python3 -I scripts/lint-cve-safe-status.py` and `python3 scripts/lint-infra-no-human-steps.py` on the changed files pass.
- [ ] AC6 No commit message or PR body closes #12867, #9421 or #12008; they say `Ref`.
- [ ] AC7 After the merge, Phase 2's records exist and #12867 is open.
- [ ] AC8 No dispatch, apply or host contact happened for this PR.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only, no UI surface)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings A to G and the amendments, in `decision-challenges.md`. Architecture review dissented on the 30-minute bound; ruling D now says what it excludes.

### Product

**Status:** reviewed
**Assessment:** CPO, 2026-12-01: CHANGES with mechanical text edits, applied. No user-challenge; one taste item (the post-flip CI jump dial) taken as check (d).

## Risks

- PR 13154 also appends to ADR-327 and already conflicts there (its addendum and the 2026-11-30 one share an anchor). An append at the end of the file falls in that same conflict.
- The rulings can go stale. Each number is dated, and the re-read says when it is taken again.
- Reopen condition (ii) uses the upper bound, so sparse executions can reopen C needlessly. The CTO accepted that as cheap.
- The partial order may run long: #13116 and #13117 have no PR.

## Sharp Edges

- Do not write the addendum's numbers from memory; copy the tables.
- A merge of this PR triggers no infra apply (`apply-web-platform-infra.yml` `on.push.paths` names no `knowledge-base` path), but the
  rule to read `main`'s state first still holds for any later infra PR.
