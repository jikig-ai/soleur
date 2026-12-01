---
title: "chore(infra): retire the inngest cutover-flip silence canary, and stop the two gaps that left it open"
date: 2026-11-30
slug: chore-retire-inngest-flip-silent-canary
branch: feat-one-shot-12953-retire-flip-canary
issue: 12878
type: chore
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-11-30. **Agents:** CTO (two consults), spec-flow-analyzer, test-design-reviewer. The full
agent and skill fan-out was skipped (loaded host, exact precedent; `decision-challenges.md` row K).

**Key improvements:** the merge freeze found and turned into a recorded gate; the ack moved to after the go; a stop branch
for an over-broad destroy and a rule on re-running an acked run; the suite triage corrected (three rows retargeted
instead of deleted, seven shared `CANARY_*` consumers, new rows for checks that had none); the override scan hardened
against CRLF and against a voided override with no tracker.

## Overview

The one open Better Stack incident, `soleur-inngest-cutover-flip-silent-canary-prd` (incident 1054716397, mirror issue
#12953), is a throwaway positive control that was designed to read 1 forever. Nothing is down. Its `started_at`
(2026-11-19T00:14:59Z) precedes the alert's `created_at` (cause unmeasured, see "Corrected timeline"). It was due for removal
by 2026-11-20T00:17Z, and nobody held the removal.

This plan delivers three changes in order:

1. **Sibling PR (merge first, about now).** The incident mirror stops commenting on an incident it has already mirrored;
   the follow-through gate stops accepting a session-held executor as an override; a probe enrolls #12878 in the daily
   sweeper. Touches no apply path.
2. **PR 13218, the retirement.** Deletes the canary pair, keeps its two `-target` lines for the one destroying apply.
   Built and reviewed now. **Held as a draft** until #12931 step 6 is recorded green and the owner gives the go.
3. **Cleanup PR** after the destroy is proven: the two kept `-target` lines and the two census entries go.

**Note, 2026-12-01:** step 6 is recorded green and the freeze ended 2026-11-30T19:37:21Z (#12931 comment 7289711259). What
holds 13218 now is the Phase 3 gate and the owner's go.

`Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).`

## Research Insights

**Premise validation (2026-11-30, 17:05-17:20Z).**

| Claim | Result |
|---|---|
| Incident 1054716397 open, unresolved, unacknowledged | Held. Uptime API: `Started`, started 2026-11-19T00:14:59Z, `resolved_at` null |
| Incident 1051496324 resolved 2026-11-19T00:15:00Z | Held (vendor time; who resolved it is unmeasured) |
| #12878 and #12953 open; #12726 closed | Held. #12953 carries 1,165 comments (REST `comments`) |
| "Which run applied the canary is not measured" | **Now measured.** Run 44427650696 (push of `52bf12cc5`, #12704's merge, 2026-11-19T00:16:17Z). Log: `Plan: 2 to add, 2 to change, 0 to destroy`, alert `Creation complete [id=905828/2988798454]`, `Apply complete! Resources: 2 added, 2 changed`. The job went red **after** the apply, at the `deploy-status` ingress probe (HTTP 000000), so the run read as a failure. [Note 2026-12-01: "and nobody saw that the canary was live" was removed here; who read the run is unmeasured] |
| "The dated reads had no executor" | Held, and sharper: #12865 **tripped** the soak follow-through gate and bypassed it with its override comment. The justification named in-session Monitor loops |
| "The per-merge apply will run on merge" | **False today.** See below |
| Compensating controls (CTO E condition) | Held. Heartbeats `soleur-inngest-luks-key-probe-deadman-prd` and `soleur-inngest-server-probe-prd`: `up`, not paused |
| Collision pre-check | Only our own PR 13218 and an unrelated match (#9051, codex). No conflict |

**The finding that changes the order of work: the #12931 merge freeze.** Runbook `cloudflare-account-migration.md`,
bullet "Merge freeze" and Phase 3 step 6. Until step 6 is recorded green on #12931:

- no change under `apps/web-platform/infra/**` merges unless it belongs to #12931;
- every push-path merge carries the skip token; the latest green apply-workflow push runs (46309398187, 46248816491,
  46165910913, 45382769835) ran `preflight` and **skipped** the `apply` job;
- step 6 compares the live plan to an exact address list. Two canary deletes in the plan would stop it;
- stage 2 of an unskipped apply is an ungated SSH replace on live web hosts, and the destroy ack is a count-style ack
  that would cover any other destroy in the same MAIN plan;
- a merge with the skip token would consume the ack: a `workflow_dispatch` run has no commit message, so it cannot ack.

So PR 13218 cannot merge today, and no interim live write is safe (pausing the alert is drift in step 6's plan).

**Note, 2026-12-01:** the freeze ended 2026-11-30T19:37:21Z. The freeze clauses of this section are the record of 2026-11-30.

**Precedent.** `d875862923` (#12268, 2026-11-07) retired the egress-gw canary; #12306 removed the kept lines. Measured
there: run 42369320061 `2 destroyed`; the incident left the vendor's open list and the mirror issue closed itself at
12:02Z, about 20 minutes after the apply (corrected 2026-12-01 from "about 1 h after the merge"); nothing was resolved by hand.

**Learnings applied.**
- `2026-11-06-a-single-merge-ack-needs-a-recovery-line-and-i-wrote-two-claims-the-panel-measured.md`: recovery path and
  shared concurrency group `terraform-apply-web-platform-host`. Its recovery branch "remove the targets and entries
  together" is **wrong before the destroy is proven** (it orphans the pair in state); corrected below.
- `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`:
  re-derive every count on the rebased tree.
- `2026-09-27-an-import-block-...-a-count-ack-reaches-every-destroy.md`: the ack scope check before merge.

**Mirror volume (REST).** 11047: 1,187 comments; 12953: 1,165; 12925-12928: about 780 each; 11048/11049: about 690;
12726: 596. No tracked file reads the "Still open" comments. A GraphQL listing that included `comments` answered 504.

**Property List.**
P1 the canary pair no longer exists in the vendor or in state, and nothing else is destroyed with it.
P2 the production alert stays armed, unpaused, `higher_than 0`.
P3 a retirement with a date has an executor that outlives the session that wrote it.
P4 an open incident produces exactly one open issue and no unbounded comment stream.
P5 the tracker and runbooks say what is true.

**Cut List.** Generic `retire-by` probe (P3, the existing sweeper covers it). Date-based red check on any `*_canary`
resource (P3, reds unrelated PRs). 24 h comment throttle, `--edit-last`, age backoff (P4, silence covers it). Canary
label downgrade by cause text (no property; a P1-suppression lever). New cleanup tracker issue (P3, #12878 is the tracker
and its probe does not pass until the cleanup lands). New ADR amendment (F5). Window pin in the flip suite for the two
kept `-target` lines (G4c requires the targets in 13218's own diff; after merge, the Phase 4-5 procedure plus the #12878
probe).

**Domain-agent fan-out.** Two CTO consults. Repo, learnings and registry agents were skipped: exact precedent, loaded
host (see `decision-challenges.md` row K).

**Corrected timeline (2026-12-01).** PR 12865 created the pair in the config. Run 44427650696 (push of PR 12704) first
applied it: its Terraform apply step succeeded 2026-11-19T00:17:32Z-00:17:37Z, and the run went red later, at the
deploy-status probe. The vendor alert `created_at` is 2026-11-19T00:17:34Z. The incident `started_at` 00:14:59Z precedes it
(cause unmeasured, consistent with window back-dating). That the evaluator delivered a non-zero value for this predicate is
an inference; the discriminating control is the production alert, inverted in the same apply, which had opened no incident
at the one read on 2026-11-30 (17:35Z to 17:41Z, by exact name). One incident does
not show continued evaluation.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| Retirement PR merges and its push apply destroys the pair | The merge freeze forbids it until #12931 step 6 is green | Build and review now, hold as draft, gate the merge on recorded reads |
| "Prefer small inline fixes in the same PR" | 13218 is held; its merge is an owner-authorized destroy | Sibling PR for the workflow fixes (CTO C) |
| Precedent recovery: remove targets and entries | Orphans the pair if the destroy never applied | Corrected recovery (CTO I) |
| "update ADR-218" | CTO F5 (2026-11-17): the retirement adds no amendment | Dated bracketed pointers only [note 2026-12-01: on four sites, row L adds the Enforcement bullet to row J's three] |
| Close #12878 "if its four-part gate holds" | The gate holds today; the executor is the probe | Post the late read now; the sweeper closes #12878 when the probe passes |

## Implementation Phases

### Phase 0 — Records that are true today (no merge, `gh` only)

0.1 Comment on #12878, labelled a **late read**: run 44427650696 applied the canary at 2026-11-19T00:17:34Z, so the
    "NOT applied" comments of 11-18 and 11-19 are wrong; the +25 min, +4 h and +24 h reads were **missed** and are not
    reconstructed; today's values for all six items of "The two reads"; retirement trigger (iii) satisfied; the
    compensating heartbeats are up and unpaused; residual accepted (no live positive control after retirement, and one
    never-resolved incident does not prove continued evaluation). Re-read every value before posting.
0.2 #12953: remove `priority/p1-high` and `action-required`, add `priority/p3-low`, one comment saying what it is and
    that it closes itself after the retirement apply. Keep `ci/betterstack-incident`, the body marker and the open state.
    Never close it: closing files a fresh P1 at the next run. `file_one` sets labels only at create, so the mirror does
    not undo this.
0.3 Hold comment on #12931 for PR 13218, in the form used for #13189: draft, not armed, not enqueued until step 6 is
    recorded green. Say that it touches the apply push path and carries no skip token.

### Phase 1 — Sibling PR (new worktree and branch, e.g. `feat-one-shot-12953-mirror-silence`)

Tests first in each step.

1.1 **Mirror silence** (`scripts/betterstack-incident-mirror.sh`).
    - `file_one`: the matched-issue branch becomes `unchanged=$((unchanged + 1))`. The `touched` append after the
      `if/else` stays and covers both branches: without it the resolve pass closes a live issue.
    - `handle_paged`: existing degraded issue gives `degraded_action="unchanged"`, no comment. Not `none`.
    - `emit_verdict`: the sum is `created + unchanged + resolved`; print `unchanged=` in place of `commented=`.
      `mirrored` / `no_incidents` tokens do not change, so the workflow and the Sentry step do not change.
    - Header step 2 text; `commented` initialiser replaced.
    - `scripts/betterstack-incident-mirror.test.sh`: rows in Guard 1. Re-derive `MIN_PASSES` and `MIN_GH_ASSERTS` from a
      run.
    - ADR-298: a dated amendment under Decision 1. `cron-egress-blocked.md` residual B: the "keeps posting every 15
      minutes" sentence gets a dated correction.
1.2 **Override gate** (`.claude/hooks/ship-soak-followthrough-gate.sh`).
    - Replace the bare `grep -q` override test: read from each override line to the next blank line (a short awk over
      `PR_BODY`). If any such paragraph matches `in-session|session-held|until-loops?|Monitor (tool|until|loop)`
      (case-insensitive), do **not** `exit 0`; fall through to normal enrollment detection. Safe under `set -eo pipefail`.
      Strip a trailing `\r` first and end the paragraph at `/^[[:space:]]*$/`: with CRLF bodies the paragraph would
      otherwise swallow the whole body.
    - A voided override with **no** tracker reference in the corpus is denied too: the hook exits 0 on an empty `REFS`.
    - When voided, the denial names the matched phrase and does not offer the override again. Negated wording ("not
      session-held") is judged by enrollment.
    - Denial text, `plugins/soleur/skills/ship/SKILL.md` option 3 and `.claude/hooks/README.md`: "A session-held executor
      is not an override. A human-gated decision is an exit-5 probe."
    - `SOAK_RE` stays byte-identical (parity pinned by `ship-soak-followthrough-enrollment-gate.test.ts`).
    - Keep the literal `gate-override: soak-followthrough-enrollment` in the hook (the same test asserts it).
    - `.claude/hooks/ship-soak-followthrough-gate.test.sh`: rows in Guard 2; `MIN_ASSERTIONS` re-derived.
1.3 **Retirement probe** `scripts/followthroughs/inngest-flip-canary-retired-12878.sh` + `.test.sh`.
    - Reads: the checkout's `betterstack-logs-alerts.tf`, `apply-web-platform-infra.yml`,
      `test-infra-privileged-tier-census.sh`; open `ci/betterstack-incident` issues through `gh`. `GH_TOKEN`
      only, with `--repo jikig-ai/soleur` fixed in the probe. No Better Stack token.
    - **Note, 2026-12-01 (PR 13220's probe):** condition 2 now matches any OPEN issue whose title contains
      `soleur-inngest-cutover-flip-silent`, so an open **production** mirror issue is also exit 5, not exit 0.
    - Conditions: (1) no canary resource block declared; (2) no OPEN issue whose title is **exactly**
      `[ci/betterstack-incident] soleur-inngest-cutover-flip-silent-canary-prd`; (3) neither canary address in the apply
      workflow nor in the census.
    - All true: exit 0. Any false: exit 5 naming which. Any unreadable file, `gh` failure or a list at its limit: exit 3.
      Never exit 1. xtrace refusal 78 as siblings do. `# RETIREMENT:` header line listing its registration sites.
    - Register in `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`
      (precedent fe86b019d2). **Fallback:** if any lint demands a `scripts/lib/` edit, move the probe and suite to 13218
      and ship 1.1 and 1.2 alone. Never silence the lint. On the fallback,
      add **no** directive until the probe is on `main` (the sweeper only logs a missing script); the #12931 hold
      comment is the interim pointer.
    - Residual, stated in the header: exit 0 does not prove the vendor objects are gone (condition 2 proves only that no
      mirror issue is open). Phase 4.2 is that proof, and Phase 5 does not open before it. [Note 2026-12-01: nor before the gate of
      4.1 and 4.5.]
    - #12878 body: label `follow-through`; unfenced directive with
      `script=scripts/followthroughs/inngest-flip-canary-retired-12878.sh`, `earliest=2026-12-07T00:00:00Z`,
      `secrets=GH_TOKEN` (the shape of the live #12846 directive). Added when the sibling is
      ready, before `gh pr ready` (the soak gate checks it).
1.4 **Postmortem** `inngest-cutover-flip-silence-alert-false-incident-2026-11-12-postmortem.md`: recovery at
    2026-11-19T00:15:00Z, applied by run 44427650696, status `resolved`, the missed reads, the retirement row.
1.5 Learning under `knowledge-base/project/learnings/`: an apply can succeed inside a red run; an override that names a
    session as the executor is an absent executor.
1.6 Ship on green. Pre-merge re-check: diff paths against the apply push paths and both step 6 `git log` lists (print
    nothing); no `D5-REOPEN-REVIEW` comment newer than the last step 6 dispatch is pending (never merge between that
    comment and the dispatch); confirm no workflow the merge triggers feeds this Terraform root.

### Phase 2 — PR 13218, the retirement (build and review now, rebase on the merged sibling)

2.1 `apps/web-platform/infra/betterstack-logs-alerts.tf`: delete both `inngest_cutover_flip_silent_canary` blocks with
    their lead comment and the `inngest_cutover_flip_silent_canary_sql` local with its comment. Rewrite the sections
    THE CANARY, RETIREMENT, DELETION TRAP as one short past-tense record (incident `started_at` 2026-11-19T00:14:59Z, still
    open, `resolved_at` null, at the one read on 2026-11-30; created by PR 12865, first applied by run 44427650696,
    removed from the config by 13218, kept targets until the cleanup PR; corrected 2026-12-01, see "Corrected timeline"). FALSE-SILENCE RESIDUAL: "no
    live positive control".
2.2 `.github/workflows/apply-web-platform-infra.yml`: **unchanged**. The two bare lines stay.
2.3 `tests/scripts/test-infra-privileged-tier-census.sh`: append to `INTENDED_DESTROYS["apps/web-platform/infra"]`, after
    the ghcr entries (the ceiling suite's M29 anchor starts at `ghcr_read_user`), both
    `logtail_exploration_alert.inngest_cutover_flip_silent_canary` and
    `logtail_exploration.inngest_cutover_flip_silent_canary`, reason `#12878`.
2.4 Counts, each re-derived from a run on the rebased tree, never edited to fit. Expected from today's tree:

| Site | Now | Expected |
|---|---|---|
| `betterstack-alert-structure.test.sh` `CENSUS_FLOOR_ALERTS`, `CENSUS_FLOOR_EXPLORATIONS` and header prose | 24 | 23 |
| `betterstack-alert-structure.test.sh` `GUARD_CENSUS_FLOOR` | 19 | 19 |
| `logs-alert-query-period-ceiling.test.sh` `EXPECT_BLOCKS` | 24 | 23 |
| `betterstack-send-failed-alert-mutation.test.sh` `s.count(old) ==` and its TWENTY-FOUR comment | 24 | 23 |
| `inngest-cutover-flip-silent-alert.test.sh` `HDR_N`, `RAW_HDR_N` | 4 | 2 |
| same, production SQL local consumers | 2 | 1 |
| same, `PRESENCE_ROWS` / `MUT_ROWS_EXPECTED` | 69 / 87 | re-derive |
| `egress-gw-probe-silent-12180.test.sh` `EXPECTED_REFERRERS`, `MIN_ASSERTIONS` | 5 files / 427 | unchanged; comment only |

2.5 `apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh`, by row (test-design review applied):
    - **Delete presence rows and code:** the canary presence rows, `CANARY_*` variables, `REPLACE_LINE`, `CANARY_LINE`,
      the anti-collision scan, the parity rows with `strip_alert` / `strip_expl` / `fmt_eq` / `cut_tc` (no other user),
      the canary `-target` row, the two canary `pin_row` calls, and the `INFRA` mutate case (M16 was its only user;
      `INFRATF` stays).
    - **Shared consumers that abort under `set -u` if missed:** the `_nonascii` loop, the `S3_FLIP` loop, the
      `lower_than` union, the lifecycle union, the `SPAN_BAD` loop, `RAW_FLIP`, the pin rows. Also `RB_INTERP_N` 2 to 1
      and every "four flip blocks" text.
    - **Delete mutation rows whose only subject is the canary:** M6, M7, M8, M8b, M9, M9c, M10a, M10b, M11, M15, M16, R12,
      R15, R31.
    - **Retarget, do not delete** (each is the only row of a surviving check):
      R1 (append a second production SQL local to the alerts file: the `DEF_P_TF` half; drop `mutate`'s sixth argument,
      R1 was its only user); M8c (production exploration reads another local); M14a (production alert name);
      M9b (text "the paging windows drifted"); R8 (text "the exploration's source variable is not
      local.vector_prd_source_id"); M14 / R7 / R29 (third header, production name); M14b (decoy carries the production
      name); R10 (consumer count 1); R25 (hide the **production** SQL local: the only row naming the `${` half of S2; keep
      the planted local on one line so `RAW_P_N` stays 1).
    - **Re-text:** R18, R19, R20, M14, R7 ("is 5" to "is 3"), and the "host exactly once" message (no `replace()`).
    - **Add** one row each for checks that have none: host-exactly-once (a second `'soleur-inngest-prd'` conjunct),
      `RB_INTERP_N` (URL interpolation dropped from `incident_cause`), `S3_FLIP` (a canonical `note = <<-EOT` in
      production metadata).
    - **Keep and relabel** the must-PASS rows R11 (padding tolerance) and R22 (the only guard of `B4_TAIL` over-fit).
    - `FLIP_ALERTS = ("inngest_cutover_flip_silent",)`, **with the comma**: without it the mirrored rows iterate characters.
    - Keep `RAW_HDR_N`'s label regex wide (`[A-Za-z0-9_-]*`).
    - The runbook and standing-table rows match by prefix, so a retirement record naming `..._silent_canary` would satisfy
      them: anchor them on a non-identifier boundary and make A9 / A10 rename only the bare name.
    - Deleting parity leaves the production exploration's `team_name`, `chart_type` and `variable_type` unpinned here: pin
      them in `pin_row "production exploration"`.
    - Predicted targets (measure, do not fit): `PRESENCE_ROWS` about 55, mutation rows 73 plus one per new row. The
      presence floor is `-lt`, so set it to the printed count.
    - For each surviving check, name the row that reds it. A check with no row is a finding, not a deletion.
2.6 Docs: `inngest-server.md` silence-alert bullet (past tense, retirement record, corrected recovery);
    `betterstack-log-query.md` flip bullet; `apply-web-platform-infra-job-rationale.md` throwaway paragraph;
    ADR-218 dated bracketed pointers on the 2026-11-17 Canary and Alert count bullets and the 2026-11-18 count sentence
    (24 to 23 managed) [note 2026-12-01: four sites, the Enforcement bullet too (row L)]; comments in `infra-validation.yml` (the flip step), `tests/scripts/lib/hcl-effective-text.sh`
    line naming the canary, and the egress probe test's scoping comment. **Do not write the egress canary's resource or
    alert name in any new file**: the egress probe test derives its referrer set by `git grep`.
2.7 Draft the ack commit message only (the two addresses in prose, then the token alone on its line). The commit itself is
    made in Phase 3.8, after the go: a rebase would otherwise leave it out of last place. The repo squashes with commit
    messages (`COMMIT_MESSAGES`, read 2026-11-30); verify the rendered squash body at enqueue time.
2.8 Review, CI green, stop. Draft, unarmed, unenqueued.

> **Phase 3 amendment, 2026-12-01 (CTO).** This note replaces conflicting text in Phase 3 and 4 below.
>
> - The freeze ended 2026-11-30T19:37:21Z.
> - The plan read is mandatory, not "unmeasured". Read it on the rebased pre-ack head, from a run on that head SHA, exit 0,
>   not truncated. Compare the full address-and-action list: baseline (a) plus exactly the two canary deletes.
>   What binds it (`infra-validation.yml`, read 2026-12-01 on run 46607607325): the plan is a `-refresh=false` plan of the
>   merge ref, so it compares config to state and shows no live drift; the job publishes it as one sticky PR comment with no
>   SHA and no run id, which a later run overwrites, so the comment is not evidence. The evidence is the log of job
>   `plan (apps/web-platform/infra)` of the run whose `headSha` is the planned head: its checkout line reads `HEAD is now at
>   <merge> Merge <headSha> into <base>`, and the `message:` input of its comment step holds the plan with
>   `(exit code: 0)` and a `Plan:` line. `<base>` is the base of the push-path `git log` of this note.
> - The ack commit is tree-identical (empty diff) to the planned head.
> - At enqueue, repeat reads 3 and 4 (a recovery's drift read: see the Recovery note) and require `git log <base>..origin/main -- <every apply push path>` empty and no
>   push-path PR queued; else rebase and reread. A push-path PR that joins later means dequeue.
> - The go is voided only by a changed address or action list.
> - Ruling Q: PR 13240 (the dead-man's arming exemption) is merged before 13218 is enqueued.
> - The rendered squash message passes the checks of `ack-commit-draft.md`.
> - Enqueue reads require rc 0, a fresh `git fetch origin main`, and a complete `Plan:` summary line. An empty output from a
>   failed or stale read is not a clean read.
> - The apply push paths are `apps/web-platform/infra/**` minus the four negated subroots (`rung2-rehearsal/`,
>   `inngest-provision-rehearsal/`, `git-data-root-key/`, `lb-staging/`), `.github/workflows/apply-web-platform-infra.yml`
>   and `tests/scripts/lib/destroy-guard-filter-web-platform.jq`.

### Phase 3 — The gate on merging 13218 (all required, recorded on #12878 and #12931)

1. #12931 step 6 recorded green (dispatched run green, then the first drift run after it exactly (a): 8/1/6).
   **Note, 2026-12-01:** recorded (#12931 comment 7289711259). Added (ruling Q): PR 13240 merged
   (`gh pr view 13240 --json state,mergedAt`).
2. The step 6 dispatch log: stage 1 planned no resource change.
3. The newest drift run shows exactly (a); the second step 6 `git log` from its `headSha` prints nothing. (The drift run
   alone cannot prove the ack's scope: it plans main without 13218.) **Note, 2026-12-01:** as worded it cannot pass once
   13218 is on main unapplied; a recovery's drift read is in the silence-alert bullet of `inngest-server.md`.
4. No run active or queued in **any** workflow of the group `terraform-apply-web-platform-host` (step 6's loop), and no
   other push-path PR in the merge queue: the guard scans every commit message in the push, so a grouped push could
   share the ack.
5. A plan of the PR head is read: the PR's `infra-validation` plan if it prints addresses (unverified), otherwise the go
   request says **unmeasured** in words. When readable it is (a) plus exactly two canary deletes.
   **Note, 2026-12-01:** it prints addresses; the amendment says what binds the read.
6. `soleur-inngest-luks-key-probe-deadman-prd` is up and unpaused, re-read that day. Paused or absent: hold.
   **Note, 2026-12-01:** also PR 13240 merged (ruling Q), read again in the pre-enqueue list. Until it merges, the
   twice-daily reconcile (`heartbeat-manifest.ts`) exempts a re-pause of this dead-man, so "unpaused today" would not hold
   through the window. Added: 13218 carries the `parked` label, which fails the required `secret-guards` check
   (`scripts/ci-parked-hold.sh`). The label comes off only after the go of item 7.
7. The owner's typed go naming PR 13218 and the address-and-action list of the plan read. The session instruction "analyze and fix this incident" predates the freeze
   finding and is not read as that go.
8. Rebase; re-run the R3 suites; re-derive 2.4; then the ack commit as the last commit; then the `parked` label
   off (after the go only), ready, enqueue alone, watch.

### Phase 4 — After the merge

4.1 Watch the apply run. Required in its log: the acked destroy group names only the two canary addresses;
    `Plan: 0 to add, 0 to change, 2 to destroy`; `2 destroyed`. **Read the plan and apply lines, not the run's
    conclusion**: 44427650696 applied and went red later.
    **Note, 2026-12-01 (ruling U):** met by ONE run's log, the acked run's or a recovery run's: in the step `Terraform apply`
    of the job `apply` (stage 1), the `Apply complete!` line reads 2 destroyed, both canary destroy lines are there, and no
    state-save error. The step `Terraform apply (SSH-provisioned resources, over the bridge)` prints its own
    `Apply complete!` line: not this read. If no single run meets this, 4.5 gates Phase 5.
    **Any other address, or a destroy count other than the canary deletes that remain for that run: stop.** No cleanup PR, no resolve; post the list on #12878 and to the
    owner; the repair is its own PR with its own go.
4.2 Read-only vendor reads: the canary alert 2988798454 and exploration 905828 are gone; the production alert 2988725419 is
    unpaused, `higher_than`, `0`; object rows in the trailing 900 s.
    **Note, 2026-12-01 (ruling S):** what "absent" and UNREADABLE mean, with host and token, is in the silence-alert bullet
    of `inngest-server.md`.
4.3 Incident 1054716397 leaves the open list and the mirror closes #12953 (precedent: about 20 minutes; corrected
    2026-12-01 from "about 1 h"). **Note, 2026-12-01:** read the incident by id and record `resolved_at`. Resolved but
    #12953 open is a mirror fault only once one whole mirror run created past `resolved_at` has finished (it is scheduled
    every 15 minutes; allow that); open with both objects absent is an orphan (needs 4.2 only); a non-200 is unreadable. If it is still open 4 h
    after the apply, ask the owner for a per-command go to resolve it by API, and only once 4.2 proved **both** objects absent (a resolve
    over a live alert re-fires; a resolve over an orphan hides it). Never close #12953 by hand first.
4.4 Post the reads on #12878; clear the note on #12817 (no canary declared).
4.5 **Added 2026-12-01 (rulings T and U).** Gates Phase 5 (cleanup PR ready or enqueued) only if no single run met 4.1;
    otherwise 4.1 + 4.2 + 4.3 suffice. The evidence is a `scheduled-terraform-drift.yml` run on main, created after the apply
    completed, whose `headSha` contains 13218 unreverted, read in its job `drift-check (apps/web-platform/infra)`. The
    event is always `workflow_dispatch` (the schedule is `cron-terraform-drift`, 06:00 and 18:00 UTC, so a filter on
    `event=schedule` returns nothing). A person-dispatched run counts; never dispatch one for this without a typed go.
    Exit 0 passes: after the log timestamp, a whole line equals `No drift detected in web-platform`. The plan step prints
    it only when its plan exit code is 0, and the job's conclusion does not show that code (run 46496774939's job is
    `success` with exit 2). A substring match is not this read: the job `drift-check (apps/web-platform/infra/sentry)` prints
    `No drift detected in web-platform/sentry` (same run).
    On exit 2, read the #10835 comment at the `#issuecomment-` URL the job log prints (bind by that URL, not by time; run 46496774939 prints 7289684996): a `Plan:`
    line (end of plan, so not truncated), both production refresh lines
    (`logtail_exploration.inngest_cutover_flip_silent` and `logtail_exploration_alert.inngest_cutover_flip_silent`), and no
    canary address anywhere. Missing URL or `Plan:` = UNREADABLE. Failed leg or UNREADABLE: next run. Provoke no apply.
    **Lead note, 2026-12-01:** after a state-save error the exit-2 read can pass only once a later push-path apply has saved
    state; the repo provokes no apply for it.

**Recovery if the ack run never applied** (superseded, failed, skipped). A stranded ack also halts later unacked push
applies, so recover the same day. Re-run Phase 3 reads 1-6 expecting exactly the remaining canary addresses.
[Note 2026-12-01: superseded by the Recovery note: read 3 cannot pass once 13218 is on main unapplied.]
(i) Default: a small push-path PR carrying the ack, with a fresh owner go. (ii) Otherwise, or if any other destroy
appears: restore the two blocks and drop their `INTENDED_DESTROYS` entries, keeping the targets; if one address is
already destroyed this re-creates it, so prefer (i). Never remove the targets or entries before the destroy is proven.
A dispatch is not a recovery: it cannot ack.
**Re-running the acked run is another acked apply** (a re-run reuses the push event's messages, at its old SHA):
forbidden unless its SHA is the tip of main, Phase 3 reads 1-6 are repeated and the owner gives a fresh go. [Note
2026-12-01: see the Recovery note.]

**Recovery note, 2026-12-01 (CTO; replaces the paragraphs "Recovery if the ack run never applied" and
"Re-running the acked run").** The constraints on a recovery and on re-running the acked run are in one place, the
silence-alert bullet of `inngest-server.md`. "Proven", for "never remove targets or entries", means 4.2 plus 4.1, or 4.2
plus 4.5 if no single run met 4.1 (rulings S, T and U). Orphan exit: 4.3.

### Phase 5 — Cleanup PR

After 4.2 and 4.3, and 4.1 or else 4.5, are recorded: remove the two `-target` lines and both `INTENDED_DESTROYS` entries, plus the comments that
describe the window. No ack line. Its push apply plans no change. The next sweep's probe exits 0 and closes #12878.

## Files to Edit

Sibling PR: `scripts/betterstack-incident-mirror.sh`, `scripts/betterstack-incident-mirror.test.sh`,
`.claude/hooks/ship-soak-followthrough-gate.sh`, `.claude/hooks/ship-soak-followthrough-gate.test.sh`,
`.claude/hooks/README.md`, `plugins/soleur/skills/ship/SKILL.md`, `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`,
`scripts/suite-durations.tsv`, `knowledge-base/engineering/architecture/decisions/ADR-298-betterstack-incident-mirror-github-issues.md`,
`knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md`,
`knowledge-base/engineering/operations/post-mortems/inngest-cutover-flip-silence-alert-false-incident-2026-11-12-postmortem.md`.

PR 13218: `apps/web-platform/infra/betterstack-logs-alerts.tf`, `apps/web-platform/infra/betterstack-alert-structure.test.sh`,
`apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh`,
`apps/web-platform/test/infra/betterstack-send-failed-alert-mutation.test.sh`,
`apps/web-platform/test/infra/logs-alert-query-period-ceiling.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`,
`scripts/followthroughs/egress-gw-probe-silent-12180.test.sh`, `tests/scripts/lib/hcl-effective-text.sh`,
`.github/workflows/infra-validation.yml` (comment), ADR-218, `inngest-server.md`, `betterstack-log-query.md`,
`apply-web-platform-infra-job-rationale.md`.

Cleanup PR (list corrected 2026-12-01): `.github/workflows/apply-web-platform-infra.yml`, the census entries and census
comment, `betterstack-logs-alerts.tf`, the flip suite header, the structure-suite apply-parity comment, the rationale runbook,
`inngest-server.md`, `betterstack-log-query.md` ("Until the destroy is applied"). The ADR pointers stay.

## Files to Create

Sibling PR: `scripts/followthroughs/inngest-flip-canary-retired-12878.sh`,
`scripts/followthroughs/inngest-flip-canary-retired-12878.test.sh`, one learning.

## Open Code-Review Overlap

1 open code-review issue names a planned file (first 100 open, REST): #12784 (`inngest_luks_wrong_volume` needles in
`betterstack-logs-alerts.tf`). **Acknowledge**: a different alert block; a predicate change must not ride a destroy ack.

## User-Brand Impact

- **If this lands broken, the user experiences:** no user-facing artifact changes; the operator loses the paging path for
  a silent Inngest cutover-flip unit if the production alert were deleted or disarmed with the canary.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure vector; the change reads operator
  telemetry metadata and deletes two alert objects.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** operator-only alert objects and issue hygiene; no user data, no user path.
- *Scope-out override:* `threshold: none, reason: the infra diff only deletes a throwaway alert pair and its tests; the sibling changes issue-comment volume and a ship gate; nothing a user reaches consumes either.`

## Observability

```yaml
liveness_signal:
  what: "the incident mirror's verdict line (mirrored or no_incidents, now with unchanged=) and its Sentry cron check-in"
  cadence: "scheduled every 15 minutes"
  alert_target: "sentry_cron_monitor.scheduled_betterstack_incident_mirror"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf"
error_reporting:
  destination: "workflow ::error:: plus a Sentry error check-in on any non-deciding exit"
  fail_loud: "exit 3 (read) and exit 4 (write) unchanged; no path turns an open incident into no_incidents"
failure_modes:
  - mode: "silence hides a live incident"
    layer: "workflow run log; Sentry cron monitor"
    detection: "the issue stays open with the body marker; unchanged= counts it in the run log"
    alert_route: "GitHub issue (ci/betterstack-incident) filed at first sight, p1-high, action-required"
  - mode: "retirement never executed again"
    layer: "workflow run log (follow-through sweeper)"
    detection: "inngest-flip-canary-retired-12878.sh exits 5 daily from 2026-12-07, naming the failing condition"
    alert_route: "comment on #12878 by the follow-through sweeper"
  - mode: "destroying apply strands the ack"
    layer: "workflow run log; vendor API (Phase 4.2 reads)"
    detection: "apply run log lacks '2 destroyed'; later unacked push applies halt at the destroy guard"
    alert_route: "apply failure email plus the probe's exit 5"
  - mode: "production alert disarmed or deleted with the canary"
    layer: "vendor API (twice-daily reconciler read); workflow run log (CI)"
    detection: "the twice-daily reconciler's logs-alert-paused and logs-alert-absent arms; the flip suite's paused=false and triple pins"
    alert_route: "reconciler issue; red CI"
logs:
  where: "GitHub Actions run logs; Better Stack Logs source for the host rows"
  retention: "GitHub default 90 days; Better Stack source retention unchanged"
discoverability_test:
  command: "grep -Fxc 'resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" {' apps/web-platform/infra/betterstack-logs-alerts.tf"
  expected_output: "1"
```

## Infrastructure (IaC)

### Terraform changes

Delete `logtail_exploration.inngest_cutover_flip_silent_canary` and
`logtail_exploration_alert.inngest_cutover_flip_silent_canary`. No new resource, variable, provider or secret.

### Apply path

The push-triggered MAIN slice of `apply-web-platform-infra.yml` on the merge of 13218, after the freeze. Blast radius:
the two addresses; proven by Phase 3 reads and the plan line. No downtime.

### Distinctness / drift safeguards

Kept bare targets plus `INTENDED_DESTROYS` hold the window. G4c requires the targets in 13218's own diff; after merge,
the Phase 4-5 procedure plus the #12878 probe.

### Vendor-tier reality check

Deleting frees two objects; no tier gate.

## Encryption Posture

```yaml
at_rest:
  - store: "no new store; two vendor alert objects are deleted"
    mechanism: "not applicable: the change writes no data anywhere"
    evidence: "the diff adds no resource block, bucket, volume or table"
    defends_against: "no stored data is introduced, so no new at-rest exposure"
    does_not_defend: "row contents already held by Better Stack, unchanged by this plan"
    disclosed_as: "unchanged"
    live_verification: "Phase 4.2 vendor reads"
in_transit:
  - connection: "follow-through probe to the GitHub API through gh"
    tls: "HTTPS"
    cert_verification: "on"
    does_not_defend: "a GitHub-side disclosure of public issue titles"
    disclosed_as: "unchanged; existing sweeper connection"
```

## Architecture Decision (ADR/C4)

### ADR

ADR-298: dated amendment, "an already-mirrored open incident is not commented on". ADR-218: dated bracketed pointers.
No new ADR.

### C4 views

No C4 change. Checked against `model.c4`, `views.c4`, `spec.c4`: external systems Better Stack and GitHub and the actor
founder are modeled; the edges `betterstack -> github` (incident mirror) and `github -> founder` keep their meaning: the
mirror still files, dedupes and resolves, and its `technology` "gh issue create/comment" stays true through the closing
comment. No Logs-alert count appears in edge prose. `plugins/soleur/test/c4-count-parity.test.sh` green is an acceptance
row.

## Guard Contract

### Guard 1 — the mirror stays silent without going blind

**Property.** An open incident that already has an open mirror issue produces no write, stays counted, and is never
resolved by that run.

**Assembly.** Two comment producers (`file_one` matched branch, `handle_paged` existing branch), one ledger (`touched`)
read by one consumer (`resolve_stale_issues`), one verdict (`emit_verdict`). All `gh` calls flow through `ghw`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `gh issue comment` re-added in `file_one` | RED |
| 2 | `unchanged` dropped from the `emit_verdict` sum (a false `no_incidents`) | RED |
| 3 | `touched` append moved into the create branch (a live issue is closed) | RED |
| 4 | degraded `unchanged` becomes `none` with zero open incidents | RED |
| 5 | harness: the stub's `issue comment` log line dropped from the zero-comment assertion | RED |
| 6 | must-PASS: two open incidents, one matched and one new: `created=1 unchanged=1`, no comment | PASS |

Row MD keeps RED on `gh issue create`; its `! comment` clause becomes vacuous and goes.

### Guard 2 — a session is not an executor

**Property.** A PR whose override paragraph names a session-held executor is judged by enrollment, not waved through.

**Assembly.** One override test in the hook (the only `exit 0` on the override literal), one denial text, one prose twin
(`ship/SKILL.md` option 3). Input: every override line in the PR body, each to its next blank line.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the bare `grep -q` override restored | RED |
| 2 | the scan stops at the first override line (second one names Monitor loops) | RED |
| 3 | the phrase list emptied (matches nothing) | RED |
| 4 | the scan widened to the whole body ("in-session" in an unrelated paragraph denied) | RED |
| 5 | must-PASS: #12865's paragraph with the tracker enrolled | PASS |
| 6 | must-PASS: a qualitative justification; "Better Stack monitor" in a justification | PASS |
| 7 | harness: the check() self-test count removed | RED |
| 8 | the `\r` strip removed (CRLF body, "in-session" in an unrelated paragraph) | RED |
| 9 | the empty-`REFS` arm of a voided override removed | RED |

Residual: rephrasing, or a blank line before the justification, evades it.

### Guard 3 — the retirement probe

**Property.** The probe exits 0 only when the canary is undeclared, unmirrored and untargeted, and never on an unread input.

**Assembly.** Three file reads and one issue list; one verdict function.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | title equality becomes a prefix match (the production title matches) | RED [note 2026-12-01: superseded, PR 13220's probe matches both titles by design] |
| 2 | a `gh` failure is treated as an empty list | RED |
| 3 | the second file condition (census) is skipped | RED |
| 4 | the list-at-limit check removed | RED |
| 5 | harness: an empty fixture tree reported as all clear | RED |
| 6 | must-PASS: the production alert's mirror issue open, everything else clean | PASS [note 2026-12-01: superseded, PR 13220's probe exits 5 here] |

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled forks A-I on 2026-11-30 (two consults; `decision-challenges.md`). Key: no exception to the
freeze, sibling first, silence over throttling, corrected ack recovery. No UI surface; Product/UX gate not triggered.
GDPR gate: no regulated surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "analyze and fix this incident soleur-inngest-cutover-flip-silent-canary-prd" | Phases 0-5 | mapped |
| 2 | "delete the two canary blocks and the canary SQL local, KEEP the two bare -target lines" | 2.1, 2.2 | mapped |
| 3 | "add both addresses to the census INTENDED_DESTROYS" | 2.3 | mapped |
| 4 | "flip every count/floor ... each re-derived from a run rather than edited to fit" | 2.4, 2.5 | mapped |
| 5 | "update comments, ADR-218, runbooks" | 2.6 | mapped |
| 6 | "The retirement needs the standalone `[ack-destroy]` line; merging needs the owner's go" | 2.7, Phase 3 | mapped |
| 7 | "Follow-up PR after the destroying apply succeeds" | Phase 5 | mapped |
| 8 | "Post-apply verification" | Phase 4 | mapped |
| 9 | "post the dated reads to #12878, correct its stale ... claim and close it if its four-part gate holds" | 0.1, 4.4, probe | mapped |
| 10 | "a throwaway canary with a dated retirement having no executor" | 1.2, 1.3 | mapped |
| 11 | "posting one comment per run forever" | 1.1 | mapped |
| 12 | "establish it or say unmeasured" | Research Insights (run 44427650696) | mapped |
| 13 | "Prefer small inline fixes in the same PR or name why not" | sibling PR, reason in CTO C | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| 0.1-0.2 | "post the dated reads to #12878, correct its stale" | asked |
| 0.3, Phase 3 hold | — | inferred — justification: the live #12931 freeze forbids the merge the ask assumes [note 2026-12-01: ended 2026-11-30T19:37:21Z] |
| 1.1-1.3 | "decide, via CTO for the technical fork, the minimal fix" | asked |
| 1.4-1.5 | "wg-when-a-workflow-gap-causes-a-mistake-fix" | asked |
| Phase 2 | "Retire the throwaway canary pair" | asked |
| Phase 4-5 | "Post-apply verification"; "Follow-up PR" | asked |

### Split Assessment

- Subsystems touched: 5 — apps/web-platform, .github/workflows, scripts, .claude/hooks + plugins/soleur, knowledge-base
- Planned files: about 30 over three PRs | Estimated changed lines: about 900 (mostly suite deletions)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — sibling PR, PR 13218, cleanup PR (already the plan's shape)

## Acceptance Criteria

### Sibling PR (pre-merge)

- [ ] S1 Mirror suite green; a rerun over a matched open incident records `mirrored unchanged=1` and zero
      `gh issue comment`; Guard 1 rows red as stated.
- [ ] S2 Hook suite and `ship-soak-followthrough-enrollment-gate.test.ts` green; `SOAK_RE` unchanged in both files;
      Guard 2 rows red as stated.
- [ ] S3 Probe suite green; run against today's tree with the live issue list under `env -i` with only `PATH`, `HOME`,
      `GH_TOKEN`, `GH_REPO` and `SOLEUR_FT_EARLIEST`, it exits 5 naming all three conditions.
- [ ] S4 `git diff --name-only origin/main...HEAD` prints no path under `apps/web-platform/infra`, `scripts/lib`,
      `tests/scripts/lib`, `.github/actions`, and not `apply-web-platform-infra.yml`.
- [ ] S5 #12878 carries the `follow-through` label and one unfenced directive that the sweeper's parser reads
      (`earliest=2026-12-07T00:00:00Z`; pipe the live body through `parse_directive`), and after the merge the script exists
      and is executable on `origin/main`.
- [ ] S6 No commit message or PR body line equals the ack token or the skip token; the PR body does not contain the
      override literal (the hook reads the raw body, fences included).
- [ ] S7 No `D5-REOPEN-REVIEW` comment is pending a dispatch on #12931 at enqueue time.

### PR 13218 (pre-merge)

- [ ] R1 `git grep -n 'inngest_cutover_flip_silent_canary' -- apps/web-platform/infra/betterstack-logs-alerts.tf` finds no
      resource header or local definition; `soleur-inngest-canary-absent` appears nowhere under `apps/web-platform`.
- [ ] R2 Exactly two bare `-target` lines for the pair in the apply workflow (unchanged file), and both addresses in
      `INTENDED_DESTROYS`.
- [ ] R3 Green, with counts re-derived on the rebased tree: structure, ceiling, send-failed mutation, flip-silent, egress
      probe, census, `terraform-target-parity`, `c4-count-parity`.
- [ ] R4 The PR body lists, per deleted mutation row, why its check is gone or which surviving row covers it.
- [ ] R5 (at Phase 3.8) The last commit carries the ack token alone on a line; no other commit or the PR body does.
- [ ] R6 The PR is a draft, auto-merge off, not in the merge queue, with the hold comment on #12931, until Phase 3 is recorded.
- [ ] R7 Neither the PR body nor any commit message uses a closing keyword for #12878 or #12953, or contains the
      override literal.

### Post-merge

- [ ] M1 Step 4.1 met by one run, or step 4.5 read; its stop line not hit by the run that completes the destroy (after a recovery, the recovery run).
- [ ] M2 Canary alert and exploration absent (step 4.2); production alert unpaused, `higher_than`, `0`; object rows present;
      recorded on #12878.
- [ ] M3 #12953 closed by the mirror's own run; no hand close.
- [ ] M4 Cleanup PR merged with no ack; its apply plans no change; the probe exits 0 and the sweeper closes #12878.

## Test Scenarios

- unit: Given a matched open incident, when the mirror runs, then zero comments, zero creates, `mirrored unchanged=1`.
- unit: Given a matched open and a stale incident, when it runs, then only the stale issue is closed.
- unit: Given a paged list with an existing degraded issue, when it runs, then `degraded=unchanged` and no comment.
- unit: Given #12865's override paragraph and an unenrolled open tracker, when `gh pr ready` runs, then the hook denies.
- unit: Given the probe and an open mirror issue for the **production** alert only, then exit 0 when everything else is clean.
  [Note 2026-12-01: superseded. PR 13220's probe exits 5 while the production mirror issue is open.]
- integration: Given the retirement tree, when the structure suite's apply parity runs, then the two bare targets are
  accepted only because the census lists them (remove one entry in a scratch copy: RED).

## Dependencies and Risks

- **The incident stays open until #12931 step 6 is green.** Not ours to move; an exception is the owner's priority call.
  Interim effect after Phase 1: one quiet p3 issue, no comments. [Note 2026-12-01: step 6 is green, the freeze ended
  2026-11-30T19:37:21Z; the incident stays open until 13218's destroying apply.]
- **#12931 step 6 (18:00Z window).** The sibling must not land between a review comment and its dispatch.
- **Other held infra PRs** (#13153, #13169, #13189, #13207) will queue when the freeze ends; merge 13218 alone, not grouped.
  [Note 2026-12-01: 13189 merged 2026-11-30T22:29:13Z and 13207 2026-11-30T21:50:18Z.]
- **Post-freeze counts drift.** Other alerts may land first; every count is re-derived after the rebase.
- **`earliest` may be reached before the merge.** Exit 5 then comments daily, which is the intended nag. Push it at most
  once, with a stated reason.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6.
- The ack token is matched on any bare line of any commit in the push, **including a fenced line in a message**. Never
  quote it on its own line in a commit on the sibling or cleanup branches.
- This plan lives on 13218's branch. The sibling PR either carries a copy of it or does not cite it.
- The soak gate reads this plan when a PR body cites it. Every open issue written after the keyword it scans for must be
  enrolled. In PR bodies reference #12878 with that keyword and name #12953 and #12931 in plain words.
- A red run is not a run that did not apply. Read the plan and apply lines.
- Never close #12953 by hand while incident 1054716397 is open.
