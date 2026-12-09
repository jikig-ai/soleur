---
title: "chore(bastion): record the #13157 delivery read after replace run 47296484060, the user_data headroom, and the new bastion server id"
type: chore
date: 2026-12-04
slug: chore-bastion-replace-verify-and-server-id-pins
branch: feat-one-shot-bastion-replace-verify-pins
issue: 12867
lane: single-domain
---

# chore(bastion): record the #13157 delivery read, the headroom and the new server id

## Overview

Task 5.5 of the archived bastion kernel-marker plan (#13157, closed) is the read that confirms the
owner-gated replace delivered the new template. The real replace already ran as run 47296484060:

- actor deruelle, `confirm=REPLACE-bastion@85af3093c6`, `plan_only=false`, pin 178730068;
- created 2026-12-04T08:19:10Z, READY 2026-12-04T09:19:54Z;
- preceded by the `plan_only` rehearsal 47294328811 at the same commit.

This plan:

1. Verifies task 5.5 against the runbook's done-criterion (`bastion-host.md`, "Replacing the bastion",
   step 4) and the heartbeat status, from reads already recorded first-hand. No SSH, and no live
   secret read.
2. Measures the bastion user_data headroom under Hetzner's 32,768 B cap and records it on #12867.
3. Re-pins the one live record of the destroyed server 178730068 (the active expenses row) to the
   new server 178955730. The dated history stays as it is.
4. Ticks 5.4 and 5.5 in the archived #13157 tasks.md, with citations.
5. Runs `soleur:compound` for the tail of the merged shard-table PR #13536. That step is part of
   this pipeline, before ship.

The PR says `Ref #12867`, `Ref #9421`, `Ref #12008`, `Ref #13489`, `Ref #13504`. It never says
Closes, Fixes or Resolves for any of them, and the frontmatter has no `closes:`.

## Enhancement Summary

**Deepened on:** 2026-12-04
**Sections enhanced:** 3 (Acceptance Criteria, Phase 2, Sharp Edges)
**Agents used in this pass:** none newly spawned. The plan had already been reviewed by the
eng panel (DHH, Kieran, code-simplicity), the advisor consult, the CTO agent (R1-R6) and the
learnings researcher. This is a 2-file pure-docs plan, so a wider fan-out would have added cost
without adding coverage. The deepen pass ran the halt gates and the verification sweeps inline.

### Gate results

- 4.6 User-Brand Impact: pass. Threshold is `none`, and no Files to Edit path matches the
  sensitive-path regex.
- 4.7 Observability: skipped (pure docs).
- 4.8 PAT sweep: 0 hits.
- 4.12 Scope Check: one unfenced section with all three subsections, and no `unmapped` status.
  Both `inferred` rows carry a ruling-backed justification.
- Skipped (no trigger): 4.9 UI, 4.10 encryption, 4.11 guard, 4.13 task design and 4.55 downtime.
  The replace already ran; this plan dispatches nothing.
- 4.5 network-outage: the word "SSH" appears only as the "never SSH" constraint. There is no
  network symptom, so the checklist does not apply.

### Key improvements

1. The census AC now also excludes this branch's artifacts under their archived path
   (`':!*bastion-replace-verify-pins*'`; pathspec checked: 3 tracked files without it, 0 with it).
   It also excludes `knowledge-base/project/learnings/`, so compound's learning may quote the old
   pin as history.
2. The silent-skip guard is verified: `bastion.test.sh:205` prints `[skip] terraform not installed
   locally; EGRESS/HOSTKEY/BUDGET rows not executed`. The `[skip]`=0 count in Phase 2.1 catches it.
3. Every cited fact was checked live: run, PR, issue and SHA, plus the attribution claims.
   - Runs 47296484060 and 47294328811 succeeded at 85af3093c6. Run 47303262624 contains the
     94-over line.
   - #13376 merged as 85af3093c6. #13540's head is `7add11fdb7`, and its session-state lines were
     read at that SHA. #13562 was filed (labels `type/bug`, `domain/engineering`,
     `priority/p3-low`, `meta/machinery`; milestone "Phase 4: Validate + Scale").
   - The plan cites no AGENTS rule ids.

### Negative claims verified

- "No workflow, test, fixture or code input hard-codes the live id": `git grep 178730068
  origin/main` has 5 hits, all docs or a code comment.
- "No file pins the old public IPv4": `git grep 2.29.124.45 origin/main` has 0 hits.
- "host-state.sh prints no row timestamp": its header gives the row shape without a time field.

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality (verified 2026-12-04) | Plan response |
|---|---|---|
| "update every recorded bastion server-id pin, since 178730068 is gone" | `git grep -n 178730068 origin/main` has 5 hits across all file types. Four are dated history of the 2026-12-02 arming. One is live: the active `Hetzner CPX12 (bastion)` row of `expenses.md`. No workflow, test, fixture or code input hard-codes the live id; the replace route reads its pin from the latest green run's summary. | Edit only the expenses row (R1). |
| The new server id must come from run 47296484060 | Run annotation: `bastion-pin: server 178955730, fingerprint SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU, private IP 10.0.1.70`. Terraform: `hcloud_server.bastion: Creation complete after 35s [id=178955730]`. Boot-verify: `READY` at 09:19:54.82Z. | Use 178955730 everywhere. |
| bastion-host.md:135 carries the 178730068 history on the line #13540 edits | Open PR #13540 (head `7add11fdb7`) already rewrites that line's live-state clause to name run 47296484060 and server 178955730. It keeps the 2026-12-02 ARMED history. | Do not edit line 135 (R2, R6(b)). |
| The checks must be obtained without SSH and without reading live secrets | Both reads are `doppler run ... prd_terraform` wrappers (`host-state.sh`, `arm-heartbeats.sh --status`), and no workflow wraps them. The #13540 session took both reads first-hand: status at 09:21 UTC `paused=false status=up period=60 grace=1200`, and host-state at 09:25:17 UTC `bastion fresh observed age_hours=0 kernel 6.8.0-151-generic uptime_s=76 source kern`. | Use the recorded reads as the 5.5 evidence (R3, R6(c), R6(d)). A fresh read is not taken. |
| "record headroom on #12867" | "Headroom" is the user_data stored-size headroom under the 32,768 B cap (archived plan L12, and its AC "The headroom is recorded on #12867"). The last #12867 figure, from 2026-12-02 and before the final template, was 24,916 B stored and 7,852 B left. #13376's body says 26,512 B stored and 6,256 B headroom. | Re-measure at 85af3093c6. Post one labelled figure (R6(e)). |
| The shard-table PR tail | #13536 merged 13:23:51Z. Its commit 98ed1a68f5 failed `guards-ruleset` (run 47303262624) with `ship: plugins/soleur/skills/ship/SKILL.md is 274049 bytes, ceiling is 273955 (94 over)`. The runner under-assignment issue #13555 closed at 13:04Z. | `soleur:compound` captures both. This plan writes no learning. |

## Research Insights

### Premise Validation

- #13157 is CLOSED (2026-12-04T07:52:35Z, by #13376, merge 85af3093c6). #12867, #9421, #12008, #13489
  and #13504 are OPEN, so `Ref` is right for all of them.
- Run 47296484060 is `success`, `workflow_dispatch`, headSha 85af3093c6. Actor and triggering actor
  are both `deruelle`, attempt 1. Its inputs were `plan_only: false` and
  `expected_bastion_server_id: 178730068`.
- Rehearsal 47294328811 is `success` at 85af3093c6, with `plan_only: true` and the same pin. Its
  notice: the read, the plan, the replace gate and the stock preflight PASSED.
- The real apply's shape:
  - `hcloud_server.bastion` -/+ (178730068 destroyed, 178955730 created);
  - `hcloud_server_network.bastion` -/+;
  - `hcloud_firewall_attachment.bastion` ~ (id 12194562, re-bound);
  - `Apply complete! Resources: 2 added, 1 changed, 2 destroyed`.
- The host key fingerprint and 10.0.1.70 are unchanged. The public IPv4 changed (old
  2.29.124.45). `git grep 2.29.124.45 origin/main` has no hits.
- The template is unchanged since the replace: `git diff --name-only 85af3093c6 origin/main --
  apps/web-platform/infra/` lists only `sentry/*` and `suite-durations.tsv`.
- Collision pre-check. Three open PRs name #12867:
  - #13428 (draft PR B) touches other files.
  - #13500 (raw-text user_data) edits ADR-327 and the template, and it will move the headroom figure.
  - #13540 (grace 480) edits bastion-host.md:135 and ADR-327.

  None of them edits `expenses.md` or the archived #13157 tasks.md. There are no foreign run-ledger
  rows.

### Property List (Phase 0.6b)

- P1. The record says whether the live bastion runs the #13157 template and reports its kernel
  (`fresh` / `observed`, from the new host and not the destroyed one).
- P2. The record says whether the bastion's liveness monitor is armed and up after the replace.
- P3. #12867 carries the current user_data headroom of the template the live host booted.
- P4. No record that names the current bastion server still names the destroyed one.
- P5. The archived #13157 tracker does not read as pending owner-gated work that already ran.
- P6. The session's CI and merge-queue lessons are captured once, without duplicating existing
  learnings.

### Cut List (Phase 0.6b and plan review)

Each cut names the property it would have served, what already covers it, and the ruling.

- **A fresh `doppler run` host-state / status read.** Serves P1 and P2. The recorded first-hand reads
  already cover both (R3, R6(c)). A fresh read reads prd secrets and needs the operator's typed go;
  none is required.
- **An edit to bastion-host.md:135.** Serves P4. #13540 covers it (R2, R6(b)). The takeover is one
  post-merge line.
- **Edits to ADR-327:207, heartbeat-manifest.ts:333 and the 2026-12-04 learning :101.** Serve no
  property: they are dated 2026-12-02 history that stays true (R1).
- **Ticking the archived #13157 plan's Post-merge boxes.** Serves P5, which tasks.md already covers.
  The `plan_only` box says "every other address no-op", and the real shape contradicts it
  (R6(a)).
- **Posting #13376's 26,512 B figure next to the measured one.** Serves no property when the two
  match. Cite it only if it differs (R6(e)).
- **A dated note on the `Hetzner Primary IPv4 (bastion)` expenses row.** Serves no property: the row
  carries no server id, and its "recreated with it by the 2026-12-02 replace" is still true history. Reversed at review (the pattern seat's ledger finding): the 2026-12-02 replace set the precedent of noting it, so the row
  now names the 2026-12-04 replace too.
- **Fixing the runbook step-4 predicate's false negative here.** Serves no property of this task.
  It would collide with #13540 and #13500, so it is filed as #13562 (R6(d)).

### Applicable learnings

- `2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`: measure headroom on the
  stored (gzip+base64) bytes. Treat in-tree figures as stale until re-measured.
- `2026-06-16-recurring-vendor-expense-ledger-gate-and-cost-model-refresh.md`: leave dated notes as
  they are, and add a new dated note instead.
- `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`:
  `lint-skill-body-budget.py` without `--base` exits 2 (usage), which is not a verdict. It already
  covers half of the #13536 lesson, so compound extends it rather than duplicating it.
- `2026-09-22-actions-queue-under-assignment-metrics-and-monitor.md`: the existing source on runner
  under-assignment. Compound links it.
- `2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md` item 9: read a
  run's jobs and log, not only its status. Applied here to 47296484060.
- Functional overlap: no community skill or agent covers this. All 3 registries answered.

### Key files

- `knowledge-base/engineering/operations/runbooks/bastion-host.md`: "Replacing the bastion" step 4,
  "Kernel marker" and "Heartbeat".
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`:
  - row shape: `host_role marker_state kernel_state age_hours kernel uptime_s kernel_age_hours
    source_marker`;
  - `uptime_s` is the uptime when the row was posted;
  - no row timestamp is printed.
- `apps/web-platform/infra/bastion.test.sh`: the BUDGET block prints
  `budget: raw render N B, stored (base64gzip) M B, cap 32768 B` from fixture inputs (`tpl_inputs`).
  It prints `[skip]` when terraform is absent.
- `knowledge-base/operations/expenses.md`: the row `Hetzner CPX12 (bastion)`.
- `knowledge-base/project/specs/archive/20261203-110740-feat-one-shot-13157-bastion-kernel-marker/tasks.md`:
  tasks 5.4 and 5.5.

## Implementation Phases

### Phase 1 — Evidence (read-only, no secrets)

1.1 Pin the sibling evidence to a fixed object. Read it at #13540's head SHA `7add11fdb78f15fa4f28b52dd7044a487c96c14c`.
The branch can be force-pushed or deleted, so do not read the branch name:

```bash
git fetch -q origin 7add11fdb78f15fa4f28b52dd7044a487c96c14c
git show 7add11fdb78f15fa4f28b52dd7044a487c96c14c:knowledge-base/project/specs/archive/20261204-133309-feat-one-shot-12867-bastion-heartbeat-grace-480/session-state.md \
  | grep -E 'arm-heartbeats.sh --status soleur-bastion-prd at|host-state.sh at'
```

Expected: one line containing `paused=false status=up`, and one containing `bastion fresh observed
age_hours=0` and `uptime_s=76`. If the SHA is no longer fetchable, use #13540's PR body. It carries
the same host-state figures (`gh pr view 13540 --json body --jq .body | grep -F 'uptime_s=76'`).

1.2 Apply the R6(d) predicate:

- the row reads `fresh` and `observed`;
- `age_hours` is within the 6 h marker timer period;
- `uptime_s` is no larger than (read time − 2026-12-04T08:19:10Z, the run's `createdAt`, epoch
  `1796372350`);
- the read is within 24 h of that anchor;
- the status reads `paused=false status=up`.

Recorded values: 76 ≤ 3,967 (09:25:17 − 08:19:10). Step 4's own form also passes: 76 ≤ 323
(09:25:17 − 09:19:54).

A fresh host-state or heartbeat-status read reads prd secrets and needs the operator's typed go. None
is required, because 5.5 rests on the recorded 09:21 and 09:25:17 UTC reads (R6(c)).

### Phase 2 — Headroom

2.1 Measure at the booted commit in a scratch worktree under the session scratchpad. Never use
`git stash`:

```bash
REPO=/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-bastion-replace-verify-pins
SCRATCH=$(mktemp -d -p "${TMPDIR:-/tmp}")   # use the session scratchpad dir as TMPDIR
git -C "$REPO" worktree add --detach "$SCRATCH/bkm-85af" 85af3093c6
terraform version | head -1
bash "$SCRATCH/bkm-85af/apps/web-platform/infra/bastion.test.sh" > "$SCRATCH/budget.out" 2>&1; echo "suite rc=$?"
grep -c 'budget: raw render' "$SCRATCH/budget.out"   # must print 1
grep -c '\[skip\]' "$SCRATCH/budget.out"             # must print 0
grep -F 'budget: raw render' "$SCRATCH/budget.out"
git -C "$REPO" worktree remove --force "$SCRATCH/bkm-85af"; rm -rf "$SCRATCH"
```

Headroom = 32768 − the stored figure.

2.2 Post one comment on #12867 with `gh issue comment 12867 --body-file <file>`, and capture its URL.
The comment holds:

- **The 5.5 record:**
  - replace run 47296484060 (rehearsal 47294328811) at 85af3093c6, READY 09:19:54Z;
  - server 178955730, the fingerprint and 10.0.1.70;
  - 178730068 is destroyed, and the next replace pins 178955730.
- **The two reads**, quoted verbatim and attributed to the #13540 session: status at 09:21 UTC and
  host-state at 09:25:17 UTC. Cite them by SHA `7add11fdb7` and by PR #13540, with the R6(d)
  arithmetic.
- **The headroom figure**, labelled "fixture render (bastion.test.sh tpl_inputs), terraform 1.17.2,
  at 85af3093c6". If it differs from #13376's 26,512 B stored / 6,256 B headroom, add one sentence:
  the gap is fixture versus minted secret lengths. Add that #13500 will move the figure when it
  merges.
- **A line naming the follow-up #13562.**
- **`Ref #12867`.**

### Phase 3 — Pin and archive tick (doc edits)

3.1 In `knowledge-base/operations/expenses.md`, row `Hetzner CPX12 (bastion)`, insert the R1 note
verbatim after the BORN sentence:

> `**REPLACED 2026-12-04 (#12867):** owner-gated replace run 47296484060 (rehearsal 47294328811, commit 85af3093c6) destroyed server 178730068 and created server 178955730 (cpx12, hel1, private_ip 10.0.1.70). Type and amount are unchanged.`

Leave the BORN sentence, the amount, the status, the renewal date and the
`<!-- estimate verify_by=2027-01-15 ... -->` marker as they are. Set front-matter `last_updated:` to
`2026-12-04`.

3.2 In the archived #13157 tasks.md, tick 5.4 and 5.5 (R6(a)). Append a `Done 2026-12-04:` citation
to each:

- 5.4: the rehearsal 47294328811 and the real run 47296484060, both at 85af3093c6, the gate's PASS
  for pin 178730068, and READY;
- 5.5: the two reads with their times, the R6(d) arithmetic, and the #12867 comment URL from 2.2.

Tick 5.5 only after the comment exists. Leave the archived plan untouched.

3.3 Do not edit bastion-host.md, ADR-327, heartbeat-manifest.ts or the 2026-12-04 learning.

### Phase 4 — Learning capture (pipeline step before ship)

4.1 `soleur:compound` captures the tail of #13536. It records two things:

- (a) `guards-ruleset` failed on `lint-skill-body-budget` at 98ed1a68f5 (run 47303262624):
  ship/SKILL.md was 274049 B against a ceiling of 273955 B, 94 over. The lesson: run
  `python3 scripts/lint-skill-body-budget.py --base origin/main` before pushing lifecycle SKILL.md
  edits.
- (b) Runner under-assignment (`[ci/actions-queue-health]` #13555) slowed the merge queue.

It extends or links the 2026-09-23 and 2026-09-22 learnings rather than duplicating them. A
skill-instruction change it proposes goes out as a filed issue, not as an edit under `plugins/`
in this PR.

## Files to Edit

- `knowledge-base/operations/expenses.md`: one dated note in the `Hetzner CPX12 (bastion)` row, plus
  `last_updated`.
- `knowledge-base/project/specs/archive/20261203-110740-feat-one-shot-13157-bastion-kernel-marker/tasks.md`:
  tick 5.4 and 5.5, with citations.

## Files to Create

- None in the product tree. The planning artifacts are this plan, the branch `tasks.md` and
  `decision-challenges.md`. A learning file comes later from `soleur:compound`.

## Open Code-Review Overlap

None. Open `code-review` issues were checked against `expenses.md`, `bastion-host.md` and the
archived #13157 files. Nothing matched.

## Observability

Not required (plan Phase 2.9 skip): this is a pure-docs plan. Every file it edits is under
`knowledge-base/`, and it adds no code, infrastructure or runtime surface. It reads existing bastion
signals and changes none:

- the Better Stack heartbeat `soleur-bastion-prd` (60 s, armed);
- the `SOLEUR_HOST_KERNEL` marker in `soleur-bastion-logs-prd`;
- the Sentry stages `kernel_marker_first_post` and `heartbeat_first_beat`.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The bastion has no user-facing
  role yet: sshd is masked and nothing dials it. The worst outcome is a wrong ops record. The replace
  gate refuses any pin that does not match the API, so a wrong record cannot destroy a host.
- **If this leaks, the user's data is exposed via:** no vector. No secret is read. The record carries
  only the server id, the host-key fingerprint and the private IP, which the public run log already
  shows.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** these are knowledge-base records about a host with no role
  and no user data. No user-visible path exists.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Verify task 5.5 of the bastion kernel-marker plan (the SOLEUR_HOST_KERNEL bastion issue, now closed) after the bastion replace that run 47296484060 already did" | Phase 1, 3.2 | mapped |
| 2 | "host-state shows the bastion `fresh observed`, `age_hours=0`, uptime_s no larger than the seconds since READY (bastion-host.md, \"Replacing the bastion\" step 4)" | Phase 1.1-1.2 | mapped |
| 3 | "status `paused=false status=up`" | Phase 1.1-1.2 | mapped |
| 4 | "record headroom on #12867" | Phase 2 | mapped |
| 5 | "update every recorded bastion server-id pin, since 178730068 is gone" | Phase 3.1, R1 | mapped |
| 6 | "Then run soleur:compound for the tail of the merge-pr shard-table PR" | Phase 4 | mapped |
| 7 | "Rules: never SSH, never read live secrets without operator go, no git stash, Ref (never Closes) #12867 #9421 #12008 #13489 #13504" | Phase 1.2 (no fresh read), Phase 2.1 (worktree, no stash), PR-body ACs | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Evidence from the recorded reads, pinned by SHA | "Verify task 5.5" | asked |
| Headroom measurement and #12867 comment | "record headroom on #12867" | asked |
| expenses.md dated REPLACED note | "update every recorded bastion server-id pin" | asked |
| Ticking 5.5 in the archived tasks.md | "Verify task 5.5" | asked |
| Ticking 5.4 in the archived tasks.md | — | inferred — justification: CTO R6(a); 5.4 is the evidenced replace that 5.5 follows, and leaving it unticked reads as a pending owner-gated replace |
| Follow-up #13562 (step-4 predicate) | — | inferred — justification: CTO R6(d); deferral tracked, not fixed here |
| compound capture | "Then run soleur:compound for the tail of the merge-pr shard-table PR" | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base/operations/`, `knowledge-base/project/` (archive)
- Planned files: 2 | Estimated changed lines: about 6
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] Phase 1.1 prints the two recorded read lines from SHA `7add11fdb7`, or the PR #13540 body
  fallback does.
- [x] Every added line that names the destroyed server is a record of the replace.
  `git diff origin/main...HEAD -U0 -- . ':!knowledge-base/project/plans/' ':!*bastion-replace-verify-pins*' ':!knowledge-base/project/learnings/' | grep '^+' | grep 178730068`
  must match only two kinds of line: the expenses note containing `destroyed server 178730068`, and
  the 5.4/5.5 tick citations, which contain `pin 178730068`.
  `git diff origin/main...HEAD -- knowledge-base/operations/expenses.md` shows only the REPLACED note
  and `last_updated: 2026-12-04` (and, per the review pattern seat's ledger finding, the IPv4 row's replace note). The amount, the status, the renewal date and `verify_by=2027-01-15`
  are unchanged.
- [x] The ledger check gives the same verdict before and after the edit. On the same UTC day, run
  `scripts/expenses-verify-by-check.sh` on the edited ledger, and on a copy of origin/main's ledger
  (`git show origin/main:knowledge-base/operations/expenses.md > "$SCRATCH/exp.md"`). The exit codes
  are equal, `tail -n +2` of the two outputs is identical, and neither run exits 2.
- [x] The #12867 comment exists and contains `178955730`, `85af3093c6`, `fixture render`,
  `7add11fdb7` and `Ref #12867`. Its URL is in the archived tasks.md 5.5 citation.
- [x] `grep -cE '^- \[x\] 5\.(4|5) .*2026-12-04' knowledge-base/project/specs/archive/20261203-110740-feat-one-shot-13157-bastion-kernel-marker/tasks.md`
  prints `2`. The archived plan file has no diff.
- [ ] `git diff --name-only origin/main...HEAD` lists only the two Files to Edit, this branch's
  planning artifacts and compound's learning file (and the archive moves of the plan and spec).
- [ ] The PR body says `Ref #12867`, `Ref #9421`, `Ref #12008`, `Ref #13489`, `Ref #13504`.
  `gh pr view --json closingIssuesReferences --jq '.closingIssuesReferences|length'` prints `0`.
  Commit subjects carry no bare `#N`, so ship's associated-issue detection cannot add a `Closes`.
- [x] `soleur:compound` has captured the #13536 tail (Phase 4). Any skill-instruction change it
  proposes is a filed issue, not an edit under `plugins/`.

### Post-merge

- [ ] If #13540 closes unmerged, a follow-up writes the bastion-host.md:135 state sentence (server
  178955730, run 47296484060, READY 2026-12-04 09:19:54 UTC) (R6(b)).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed

**Assessment:** The CTO agent ruled R1 through R6 (see `decision-challenges.md`):

- Only the active expenses row is a live pin.
- Line 135 belongs to #13540. The takeover is one post-merge line.
- The recorded first-hand reads meet the 5.5 bar, under the run-createdAt predicate.
- One labelled headroom figure is posted.
- Only tasks.md is ticked.

Finance and Operations are not relevant. The expenses edit is a dated identity note on an existing
row, and the amount, type, status and renewal date stay the same. No other domain has a surface
here. The Product/UX Gate does not apply, because no UI-surface file is listed.

## Test Scenarios

- Given the run 47296484060 log, when it is grepped for the pin notice, then it prints
  `server 178955730` (integration, read-only).
- Given the recorded host-state row (`uptime_s=76` at 09:25:17Z), when the R6(d) predicate runs
  against the anchor 08:19:10Z, then 76 ≤ 3,967 passes. A row from the destroyed host (2026-12-02
  boot, uptime more than 24 h) fails inside the 24 h window (unit).
- Given `bastion.test.sh` at 85af3093c6 with terraform present, when it runs, then the output has
  exactly one `budget: raw render` line and zero `[skip]` lines (integration).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- `uptime_s` is the uptime when the row was posted, counted from a boot that comes before READY.
  Anchor the comparison to the run's `createdAt`, never to READY (R6(d), #13562).
- The headroom figure comes from a fixture render. Never call it production-exact. #13500 will
  change it, so the comment names the commit it was measured at.
- Use a detached worktree in the scratchpad for the 85af3093c6 measurement, and remove it
  afterwards. Never use `git stash`. If terraform is missing, the suite prints `[skip]` and the
  budget line silently disappears. The `[skip]` count catches that.
- Cite the sibling evidence by SHA, not by branch name.

## References

- Runs: 47296484060 (real replace), 47294328811 (rehearsal), 47303262624 (#13536's red
  `guards-ruleset`).
- PRs: #13376 (kernel marker, merge 85af3093c6), #13536 (shard tables, merged), #13540 (grace 480,
  open, head 7add11fdb7), #13500 (raw-text user_data, open), #13428 (PR B, draft).
- Issues: Ref #12867, #9421, #12008, #13489, #13504. Related: #13157 (closed), #13555 (closed),
  #13562 (follow-up, step-4 predicate).
- Runbook: `knowledge-base/engineering/operations/runbooks/bastion-host.md`.
- Decisions: `knowledge-base/project/specs/feat-one-shot-bastion-replace-verify-pins/decision-challenges.md`.
