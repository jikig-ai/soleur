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

Both are done in this plan. The CTO ruled that one docs-only PR carries them: an ADR-327 addendum and one comment on
#12867. The PR changes no workflow, Terraform, test or runbook. It says `Ref #12867` and `Ref #9421`, with no closing
keyword, and both issues stay open.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation (read 2026-12-01)

- #12867, #9421, #12008, #13113, #13157, #13116, #13117, #12879, #12880 and #8124 are all open. PRs 13154 and 13239 are
  open drafts; PR 13154 reads `CONFLICTING/DIRTY`. The only PRs that name #12867 are 13154 and this branch's own draft 13252.
- **Stale candidate:** "web_hosts role-field schema with one-holder validation" is already on `main`.
  `variable "web_hosts"` in `apps/web-platform/infra/variables.tf` holds `jump` and `tunnel_connector`, each with an
  exactly-one validation. It is cut.
- **Stale wording in the issue:** the tunnel connector is on web-2, not web-1. `jump` is web-1.
- **Design gap:** the bastion is `hcloud_server.bastion` (`local.bastion_private_ip`), outside `var.web_hosts`, so
  "roles are `var.web_hosts` fields" cannot express a bastion holder. Ruling F settles the shape.
- **Baseline reproduced:** 72 concluded jobs and 3 red in 2026-11-28 to 2026-11-30 15:37Z, exactly as recorded.

### Property List

1. A reader of ADR-327 can see the measured red rate, how it was counted, and what it does not show.
2. The recovery arm and replace downtime have one binding ruling, with the conditions that reopen it.
3. The PR that adds the first dialer cannot miss the re-measure, the ordered preconditions, the role shape or the two
   carried product items.

### Cut List

- Role-field schema with one-holder validation: property 3, already on `main`.
- A narrow exit from the rehearsal: ruled against (ruling C).
- A runbook edit: the act does not change, and the bullet is where PR 13154 inserts its section (ruling A).
- A committed measurement script, a monitor or a scheduled re-read: one query, read once more at the first dialer PR.

### Measurement

**Query** (read-only; cutoff 2026-12-01T08:18:31Z; the job's whole history):

```bash
gh api --paginate "repos/jikig-ai/soleur/actions/workflows/infra-validation.yml/runs?per_page=100&created=2026-11-20..2026-12-01" --jq '.workflow_runs[].id' |
  while read -r id; do
    gh api --paginate "repos/jikig-ai/soleur/actions/runs/$id/jobs?filter=all&per_page=100" \
      --jq '.jobs[] | select(.name | test("bastion-boot-rehearsal")) | [.run_id,.id,.run_attempt,.conclusion,.started_at,.completed_at,.head_sha] | @tsv'
  done
# then, for each success or failure: the suite's last `bastion-runcmd-rehearsal: (PASS|FAIL|SKIP)` line in
gh api --allow-escape-sequences "repos/jikig-ai/soleur/actions/jobs/<job_id>/logs"
```

**Counting.** Jobs, not runs. 275 runs gave 213 job rows. A re-run copies an untouched job into the new attempt, so rows
are deduplicated on `(run_id, started_at)`. That leaves 174 executions that concluded, 33 cancelled (longest 237 s, so
none is the 18-minute timeout) and 2 skipped. The first is 2026-11-20T12:14Z, on the branch of #12995; the job reached
`main` on 2026-11-25T13:55Z.

| Reading | Red | Rate | Wilson 95% |
| --- | --- | --- | --- |
| **As a dispatch grades it** (FAIL or SKIP), all history | 5 of 174 | 2.9% | 1.2 to 6.6% |
| Job conclusion only, all history | 4 of 174 | 2.3% | 0.9 to 5.8% |
| Baseline window, job conclusion / as a dispatch grades it | 3 / 4 of 72 | 4.2% / 5.6% | — / 2.2 to 13.4% |
| Before the baseline (from 2026-11-20) | 1 of 41 | 2.4% | — |
| After the baseline (to the cutoff) | 0 of 61 | 0% | 0 to 5.9% |
| Push runs on `main` | 0 of 9 | 0% | 0 to 30% |
| Runs in a real dispatch | 0 runs | none yet | — |

The fifth red is a green job. A suite SKIP exits 0 on `pull_request` and `push` and fails on a dispatch
(`BRH_SKIP_ON_GATE_EVENT`), so a count of job conclusions misses it.

**The reds, each read from its log:**

| When | Job | Verdict | Class |
| --- | --- | --- | --- |
| 2026-11-26 10:32Z | 139848520337 | FAIL | Fixture build: `apt install` timed out (60 s attempt of a 150 s budget) |
| 2026-11-30 12:51Z | 141861473795 | FAIL | Fixture build: `apt update`, connection timeouts to the archive (`BRH_SKIP_CEILING`) |
| 2026-11-30 13:01Z | 141867079170 | FAIL | The same |
| 2026-11-30 14:43Z | 141929937516 | FAIL | Row M2 hit the 150 s boot cap at `apt_update` (`BRH_BOOT_CAP`) |
| 2026-11-30 14:56Z | 141937973390 | SKIP (green job) | Row M2 died at `apt_update`; the archive probe timed out |

**False or true.** All five are the Ubuntu archive or the fixture's apt budget. None is Docker Hub, the harness or the
template. The template and `bastion-egress.sh` have the same blobs (`ffb1e6fa7b`, `adc3ee0791`) at all five commits, on
`main`, and in the green runs around them. So 0 of 5 is a template fault. A red is false for the gate only when the real
boot would have passed, and this history cannot show that: the host reaches the same archive from Hetzner, not from a
GitHub runner, and its budgets are wider (update 2 x 240 s, install 2 x 300 s). **5 of 174 is an upper bound on the
false-red rate.** The zero true reds say nothing about the gate's power: no faulty template was there to catch.

**Clustering.** Two episodes, on 2 of 10 days with executions. The second is four consecutive executions: its span is at
least 2 h 11 min (first red start to last red end) and at most 3 h 48 min (between the green jobs on either side).
Resampling days gives 0 to 5.5%, with a design effect of 1.75, so Wilson is too narrow.
Of 116 green executions followed by another within 30 minutes, 0 were followed by a red.

**Reruns.** No red was re-run in place. The next execution on the same branch was green for 3 of 5 (after 19, 33 and 160
minutes) and red again for 2 of 5, both inside the second episode. Waiting cleared them; the minimum wait was not measured.

**Wall time of a PASS** (n=169): minimum 116 s, median 138 s, p90 190 s, p95 208 s, maximum 318 s.
**The birth** (run 46196464336): plan 7 s, apply 41 s, boot-verify 125 s to ready. A destroy has never been timed.

**Censoring.** The 33 cancelled executions are supersessions and carry no verdict. A slow execution is more likely to be
superseded, so the true rate may be a little higher.

### CTO rulings

Ruled by CTO agent, 2026-12-01. The full text of each is in `decision-challenges.md`; ADR-327 carries the binding form.

- **A (scope):** docs only. **B (rate of record):** 5 of 174 as an upper bound; quote the day-resampled interval; re-measure
  at the first dialer PR. **C (recovery arm):** keep it, no bypass, four reopen conditions.
- **D (replace downtime):** drain-then-replace, 30-minute bound, no second bastion. **E (grace):** deferred, target 480 s.
- **F (role shape):** `jump_holder` and `tunnel_connector_holders`, outside `var.web_hosts`; no code now.
- **G (issue):** #12867 stays open; two later PRs, and an ordered list of what comes first.

### Learnings applied

- `2026-07-28-a-ten-run-sample-said-unreachable-and-the-defect-was-live-at-two-percent.md`: a small window proves no absence.
- `2026-07-23-fabricated-green-unreachability-must-be-rederived-per-gate.md`: "green" was re-derived from each log's own
  verdict line. That is how the SKIP was found.
- `2026-07-03-brainstorm-re-verify-adr-deferral-triggers-against-live-state.md`: the addendum dates its numbers and says when to re-read.
- `2026-07-18-adr-ordinal-collision-sweep-and-off-box-journald-cost-surface.md`: run the infra-prose lint on ADR prose first.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
| --- | --- | --- |
| The tunnel connector moves off web-1 | It is on web-2 (`var.web_hosts`) | Stated in the addendum |
| Roles become `var.web_hosts` fields with one holder | Already so; the bastion is outside that map | Ruling F fixes the later shape |
| "3 red of 72" is the false-red rate | It counts job conclusions, and misses one green SKIP | New rate of record; the old line stands as a count of conclusions |
| "web-1 stays reachable" is the way back | Only for the jump, while the connector is not on the bastion | Ruling D, correction 1 |
| Only CI uses `ssh.` | It also carries web-1's SSH provisioners | Ruling D, correction 2 |

## Hypotheses

The network-outage checklist fires on keywords (`SSH`, `timeout`). This plan proposes no sshd, firewall or host fix.
The timeouts it describes are outbound fetches from GitHub runners to `archive.ubuntu.com`.

- L3 firewall allow-list: not verified and not relevant; no inbound path is involved.
- L3 DNS and routing: the 12:51Z and 13:01Z logs show names resolved and TCP connects timed out to several archive addresses.
- L7 TLS or proxy: not reached in those two; the 14:56Z probe connected to the pinned address and received 0 bytes in 15 s.
- L7 application: no service hypothesis is made.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing at once, because the diff is prose and nothing dials the bastion.
A wrong ruling would appear later, as a management-plane outage with no way back. A fix to the app then could not be
deployed, so a user stays on a fault (a failed save, a stuck workspace) for longer.

**If this leaks, the user's [data / workflow / money] is exposed via:** no new path from this diff. The standing residual is
that **any member of the private network can open a connection to git-data port 22** (#12880). Authentication and the forced
commands still apply. From the jump PR on, the bastion is such a member and holds a git-data credential path, so #12880
is re-decided at that PR's sign-off.

**Brand-survival threshold:** single-user incident. It is declared for the cutover this ruling binds. git-data is the
store for users' repositories, and one lost or exposed repository is one incident.

**Carried product items (CPO, 2026-11-17):** both are recorded here and as preconditions of the jump PR.
(1) the residual above, with #12880 re-decided at sign-off. (2) a user-facing check that git access and workspace
saves keep working during the cutover. Its minimum form is under Implementation Phases, Phase 1, precondition 8.

## Implementation Phases

### Phase 1 — ADR-327 addendum

Append `## Addendum — 2026-12-01 (#12867, the recovery arm before the first dialer)` at the end of ADR-327. No earlier
line changes. The addendum uses content anchors, not line numbers, and carries:

1. **The rate of record.** 5 of 174 as a dispatch grades it, 2026-11-20 to 2026-12-01T08:18:31Z; upper bound; day-resampled
   interval 0 to 5.5%, Wilson 1.2 to 6.6% as secondary. How it was counted (jobs; deduplicated; the suite's verdict line,
   not the job conclusion; the workflow and job name). The classes, the two episodes, 0 of 116 after a recent green,
   wall times. "3 red of 72" counts job conclusions and omits the 14:56Z SKIP. Sensitivity is unmeasured.
2. **The re-read.** The first PR that points any dialer or ingress at the bastion's private address carries the same read in
   its own addendum. The window opens 2026-12-01T08:18:31Z and ends at most 7 days before that merge. It covers at least 14 days and 50
   executions, deduplicated the same way, with dispatch runs reported apart. If the sample is short, that PR waits.
   Nothing enforces this automatically.
3. **The recovery arm stays, with no bypass** (ruling C): the reasons, the four reopen conditions, and the shape a
   reopened exit would start from (a credentialed zero-server read inside the approved apply job and zero in state, with the
   approval, gate, TOCTOU re-read and boot-verify unchanged, and never bound to the typed input alone; its own PR).
   The four conditions: (i) the rehearsal blocks a real recovery or replace for more than 4 h from its first red; (ii) the
   re-read is 10% or more, or shows one episode longer than 4 h; (iii) a dialer PR is about to merge without ruling D's
   fallback; (iv) before step 7 (#12871), if the jump's fallback is still web-1.
4. **Replace downtime** (ruling D): drain-then-replace, 30 minutes from the start of the destroy to a boot-verify verdict,
   the dialers moved to the fallback first. The two corrections from the reconciliation table. What web-1 must keep for the
   jump (sshd, the CI key, its pinned host key, its private address, its git-data access). The connector needs a live
   second connector on a web host before and during a replace; that PR amends ADR-114 and the connector census in
   `scheduled-inngest-health.yml`, and proves every connector host reaches all three origins. This ends the 2026-11-28 choice.
   Dispatch routes only: the push apply's SSH stage is graded by neither route's tie, and is unchanged.
5. **Grace** (ruling E): unchanged in #13113. Target before the first dialer merges: period 60, refresh 5 min, max age 900 s,
   grace 480 s (a page about 9 minutes after the last beat), on the same template replace as #13157. It is a target, not measured.
6. **Role shape** (ruling F): amends the Decision's "Roles are fields" bullet for the two roles the bastion takes.
   `jump_holder` is one string; `tunnel_connector_holders` is a set of one or two. A value is a `var.web_hosts` key or
   the reserved `bastion`, resolved through one local map; an unknown name fails the plan; no key may be `bastion`.
   `lb_weight` and `luks_monitor_profile` stay fields. No code now.
7. **What comes first** (ruling G), in order, before the jump PR opens:
   1. `main`'s web-platform deploy is green.
   2. #13113 closed: PR 13154 merged, D1 to D5 done, `paused=false status=up`, `arming_pending` gone.
   3. AC13 of #12879: a passed `plan_only` against the live bastion, under the owner's typed go. It runs before that merge
      or after D1, never between. If before, it is repeated after D3.
   4. #13157 and the grace figures, in one template change, replaced and ready.
   5. #13116. 6. #13117, which depends on it.
   7. The re-read (item 2), with the reopen conditions checked.
   8. In the jump PR's plan: #12880 re-decided; any private-network member reaching git-data port 22 named in User-Brand
      Impact; the fallback rehearsed; the no-op role commit; and the user-facing check. The check reads, before, during and
      after the flip and with no host login, (a) the `git_data_prd` heartbeat, which web hosts feed by connecting to
      git-data, and (b) one real git read and one real workspace save through the app. A failed read reverses the flip.
   The jump is one PR; the connector and registry are a second and come last.

### Phase 2 — issue record

After the merge, one comment on #12867 with the rate, rulings B to G in short form, the ordered list and a link to the
addendum, and one line added to the issue's "Preconditions" list that names the addendum and the re-read. Both edits are
run by the agent with `gh`.

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` (append)

## Files to Create

- None beyond this plan and the spec directory's `tasks.md` and `decision-challenges.md`.

## Open Code-Review Overlap

None (200 open `code-review` issues searched for `ADR-327` and `bastion-host.md`).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 with the addendum above. No new ordinal. It ends the 2026-11-28 "blue-green or drain-then-replace" choice,
answers the 2026-11-30 "revisit", and amends one Decision bullet for two roles. No status change: the target shape is
adopted by the later PRs, and ADR-114 is amended by the connector PR, not here.

### C4 views

No C4 impact. `model.c4`, `views.c4` and `spec.c4` were read for this: the `bastion` container ("It has no role yet: nothing
dials it until step 3"), `github -> bastion`, `bastion -> sentry`, `github -> tunnel`, `hetzner -> gitDataStore`,
`github -> gitDataStore`. The diff adds no human actor, external system, data store or access edge, and falsifies none of
those descriptions. `bash plugins/soleur/test/c4-count-parity.test.sh` must stay green (AC5).

## Infrastructure (IaC), Observability, Encryption Posture, Guard Contract, Task Design, GDPR

None applies. The diff edits one ADR: no server, secret, data store, connection, code file, guard or autonomous task, and no
personal data or regulated surface. The re-read in item 2 is stated as unenforced, so it is not a guard.
`soleur:gdpr-gate` was not run: its threshold trigger names a plan that processes data, and this one processes none.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "its plan must measure the bastion-boot-rehearsal false-red rate" | Measurement; Phase 1 item 1 | mapped |
| 2 | "re-rule the recovery arm ... together with replace downtime" | Phase 1 items 3 and 4 | mapped |
| 3 | "the plan must ask soleur:engineering:cto which part of this issue can land now in one PR with no dialer" | Ruling A | mapped |
| 4 | "revisit of replace downtime and of the 1200 s heartbeat grace" | Phase 1 items 4 and 5 | mapped |
| 5 | "web_hosts role-field schema with one-holder validation and no behaviour change" | Cut List; Phase 1 item 6 | descoped — justification: already on main; the later shape is ruled |
| 6 | "name in User-Brand Impact that any member of the private network can reach git-data port 22 (issue 12880) and re-decide it at sign-off" | User-Brand Impact; Phase 1 item 7.8 | mapped |
| 7 | "add a user-facing check that git access and workspace saves keep working during the cutover" | Phase 1 item 7.8 | mapped |
| 8 | "move the ssh jump, registry, tunnel connector and CI key to the bastion" | — | descoped — justification: "No dialer, jump, tunnel-connector, registry or CI-key move may merge before all of them hold" |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| ADR-327 addendum | "the measurement and the binding re-ruling recorded in ADR-327 and the plan" | asked |
| Issue comment and precondition line | — | inferred — justification: the issue is where the next session reads its preconditions, and nothing else enforces the re-read |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 1 | Estimated changed lines: 110
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] AC1 ADR-327 ends with the addendum, with its seven items; `git diff origin/main -- <ADR-327>` shows additions only.
- [ ] AC2 The addendum states 5 of 174, 0 to 5.5%, 1.2 to 6.6%, the cutoff, "upper bound", and that sensitivity is unmeasured.
- [ ] AC3 The addendum says the recovery arm stays with no bypass, gives the four reopen conditions, and gives the 30-minute bound.
- [ ] AC4 `git diff --name-only origin/main...HEAD` lists only ADR-327, this plan and `knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-rearm-ruling/`.
- [ ] AC5 `bash plugins/soleur/test/c4-count-parity.test.sh` and `python3 scripts/lint-infra-no-human-steps.py` on the changed files pass.
- [ ] AC6 No commit message or PR body closes #12867, #9421 or #12008; they say `Ref`.
- [ ] AC7 After the merge, #12867 is open and carries the comment and the precondition line.
- [ ] AC8 No dispatch, apply or host contact happened for this PR.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only, no UI surface)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings A to G of 2026-12-01, above and in `decision-challenges.md`.

### Product

**Status:** pending — CPO sign-off is recorded below by this plan's review.

## Alternatives Considered

| Alternative | Why not |
| --- | --- |
| A narrow exit bound to the API listing zero servers, now | Needs a credentialed read before or inside the decision, an `if:` on the apply job and reopened closed-shape pins, for a host with no consumer (ruling C) |
| Blue-green replace | A second name, address, key pin and firewall binding; every gate assumes one `soleur-bastion` (ruling D) |
| Retry until green inside the job | Hides a real red (ruling C) |
| Lower the fixture's apt failure rate (wider budgets, a mirror) | Not asked; the reopen conditions say when the rate matters |
| Plan only, no ADR edit | The dialer PR reads ADR-327, not an archived plan (ruling A) |

## Risks

- PR 13154 also appends to ADR-327 and already conflicts there (its addendum and the 2026-11-30 one share an anchor). An append at the end of the file falls in that same conflict.
- The rulings can go stale. Each number is dated, and item 2 says when it is read again.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not write the addendum's numbers from this plan's prose by memory; copy the tables.
- A merge of this PR triggers no infra apply (`apply-web-platform-infra.yml` `on.push.paths` names no `knowledge-base` path), but the
  rule to read `main`'s state first still holds for any later infra PR.
