---
title: "docs(key-rotation): correct the rotation record against the runs and the deploy-channel migration"
type: docs
date: 2026-12-01
slug: docs-key-rotation-record-correction
branch: feat-one-shot-key-rotation-record
issue: 11710
related: [11927, 13239, 9294, 11294]
priority: p2
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# docs(key-rotation): correct the rotation record

Ref #11710, Ref #11927 (both stay open; no closing keyword anywhere).

## Enhancement Summary

**Deepened on:** 2026-12-01, one fact-check seat (architecture-strategist) and two CTO consults. The full agent fan-out was
cut on purpose: a small docs correction. Deepen gates: user-brand, observability (pure docs), PAT, scope check, guard
contract all pass or do not apply.

1. T1 no longer claims one verdict for both routes, and carries the all-absent recovery exception (C1).
2. T2/T3/T4 say what was read and no more: 30 readings, three detectors, two separate queueing claims.
3. Dispatch order items 1 and 4 and ADR-307 (b) join the correction (C2, C3); acceptance criteria repaired.

## Overview

The key-rotation runbook and ADR-307/ADR-317 say things that the runs and the source contradict. This PR corrects
them with dated text. Docs only: `knowledge-base/` paths, no code, script, workflow or infra change, no dispatch.
Detail level MINIMAL plus the sections the gates require. Rulings R1-R6, F-A/F-B and C1-C3 are in
`knowledge-base/project/specs/feat-one-shot-key-rotation-record/decision-challenges.md` and are not re-opened here (C1, C3 and F-A are amended by the review rows).

## Research Insights

**Premise Validation (measured 2026-12-01, every run read with `gh run view`, every file at `8d260a9d21`+).**

| Brief claim | Verified? | What was measured |
|---|---|---|
| `key-rotate.yml` `redeploy` loads the narrow credentials after the apply | yes | `redeploy` needs `apply`; step "Load deploy-channel credentials" passes `doppler-project: soleur-deploy-channel`; it precedes "Re-checks", so `Verdict` (`always()`) prints `rotated_redeploy_failed` ("the redeploy re-checks did not pass (outcome skipped)") |
| That load fails on `main` since `383dc19865` | yes | `verdict=cf-account-migration-state-unreadable reason=no-credentials-none` in job `deploy`, step "Load deploy-channel credentials", of runs 46533953858 (head `383dc19865`) and 46594851637 (head `8d260a9d21`). The load itself succeeds (`exported=3`); the loader's last step, the #12931 gate, exits 2. No rotation has run since 2026-11-29, so for the rotate routes this is source plus the same loader call, not a rotate log |
| `inngest-key-rotate.yml` is affected | yes | Its `redeploy` job makes the same loader call before its only script step, and needs `apply1` (or skipped), `reboot` and `apply2`. `converge` passes through the same job. `plan` skips `redeploy` in both routes |
| PR #13239 carries the fix and is draft | yes, with a limit | Open draft; at a8c9b9b697 (2026-12-01 08:28Z) its diff held plan and spec files only, since 446aa38c8c (09:12Z) it also edits the loader action and the account-migration script with its test. The exit condition must not key on the PR merging alone |
| "A green deploy" as exit condition | needs precision | Release run 46604435718 (head `ac626b2cde`, which contains `383dc19865`) is green with job `deploy` **skipped**. The condition is the `deploy` JOB concluding success |
| Seven dev rotate runs `rotate_ok` | yes | 42114013956, 42242126927, 42247583939, 42249175972, 46299573473, 46300560771, 46301294447. All seven log `post-state copy dev: present-changed` (not only the three of 2026-11-29). `doppler_secret.inngest_{manual_trigger_secret,signing_key,event_key}_dev` all carry `ignore_changes = [value]` |
| Inngest runs 42208483875 and 42235554025 show premise 1 "in the same apply" | **partly false** | 42208483875 (`rotate both`) FAILED at `apply2` (`run_in_flight`, "this job wrote nothing"); it replaced the `random_id`s in `apply1` and is not evidence alone. 42235554025 (`converge both`) then ran `apply2_ok ... copies_equal=true`. So the Inngest evidence is the PAIR, and the app secret was recreated in a LATER apply than its `random_id`. The pair 41411331535 / 41461246883 (2026-11-02) shows the same and is earlier |
| Premise 2 still unobserved | yes | All 34 `key-rotate.yml` dispatches ever made were read: 30 `pre-state copy` (first in 41885962147, 2026-11-04), all `present`; 17 `post-state copy`, all `present-changed`; no `absent`, no `partial_absent_state`, no cancelled run. The one cancelled Inngest run (41413776120, `converge`) stopped before any apply. Limit: a copy's Doppler presence is the reading, Terraform state was not read |
| prd rotations ran without an interrupted rehearsal | yes | 42245887072 and 42458872537 (manual trigger prd, `rotate_ok`), 42250765131 (kb_drift, both copies changed). Five egress runs and the webhook run 42458754890 landed writes too |
| Contention did not occur | yes, for `key-rotate.yml` | Review 2026-12-01: the Inngest redeploys 41461246883 (release run 41462147754) and 42235554025 (42236296588, 42236296742, 42236296884) overlapped other runs, but that job holds no `web-1-swap`, so they settle nothing; plan run 41414465257 passed its serving check at 2026-11-02 08:41Z, boot not traced; 42365250045 logged one host `lock_contention`, holder not traced; the egress run 42457579433 ended `previous_not_cleared`; 41413776120 (Inngest converge) was cancelled in `reboot`, log not kept. In all 16 `redeploy` jobs that ran (7 dev, 9 prd-class) no run of `web-platform-release.yml`, `apply-deploy-pipeline-fix.yml` or `apply-web-platform-infra.yml` overlapped the job window (Actions API, 4 h look-back; positive control: the same query lists same-day runs outside the windows). The ten fully read re-check steps passed on the first pass, under one 30 s poll |
| `redeploy` binds `deploy-channel` | yes | Both workflows, since `383dc19865`; `guard` and `notify` bind none |
| The hold ended while this PR was open (Phase 0 re-run, 2026-12-01 15:31Z) | yes | PR #13239 merged 15:14Z as `f060db92d4`; run 46677262892 at that head: `deploy` success, "Deploy via webhook" and "Verify deploy health and version" success, `scope=exempt-load`; `deploy-arm.sh served f060db92d4…`, run from the lead's shell, printed CONTAINS. The last rotation dispatch is 46301294447 (2026-11-29). T1 is written closed, T7 is dropped |
| R2 backend unlocked and shared | yes | `apps/web-platform/infra/main.tf` backend `s3`, key `web-platform/terraform.tfstate`, no `use_lockfile`; dev and prd keys are declared in the same root |

**Collision check.** No open PR touches these files. The `SOLEUR_COLLISION` hits are other sessions' test runs.
**Suite coupling.** `key-rotate-workflow.test.sh` B22c-e reads only backticked cells of the Refusals and Verdicts tables
of `key-rotation.md`; this PR edits neither table, and `rotate_ok_no_redeploy` appears in prose only (it is not a token
of the script). `test-trio-baseline-census.sh` excludes `knowledge-base/`.
**Learning applied.** Sharp edge "additions only must be checked against every edit the plan itself prescribes": the
runbook edits replace sentences, so the additions-only criterion below covers the ADRs only and names its carve-outs.
**Property List.** P1 nobody dispatches into the known failure. P2 each record states what was observed and its limit.
P3 no false precondition. P4 the environment split matches the workflows. P5 the #11927 ruling is findable.
**Cut List.** Community and functional discovery, external research, SpecFlow and plan-review panel: cut, a small docs
correction with rulings already made. No new file outside the plan and spec.

## Files to Edit

- `knowledge-base/engineering/operations/runbooks/key-rotation.md`
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` (the owner-go reboot sentence, ruling Q10; the pointer note of ruling F-A was dropped with the closed form)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (two dated clauses; ruling Q8)
- `knowledge-base/engineering/architecture/decisions/ADR-307-inngest-key-rotation-route.md`
- `knowledge-base/engineering/architecture/decisions/ADR-317-key-rotation-second-dispatch-only-route-sourcing-the-inngest-route.md`

## Files to Create

None.

## Open Code-Review Overlap

None (queried 2026-12-01 against the first four files).

## Implementation

**Superseded in part (review, 2026-12-01).** Where T1, T2, T3, T3b, T4, T7, T8 and T9 differ from rulings Q1-r to Q10-r and their later
rows in `decision-challenges.md`, the rulings and the committed files win; the task text below is kept as written. Phase 0 and AC 12 use
the exit condition of ruling Q1-r, not the one quoted in T1. It was met before ship, so the open note (and rulings C1, F-A and Q2 to Q5 on its cases and its pointer)
is history: T1 ships closed, T7 is dropped, and the hold bullets of T8 and T9 say "closed".

**Phase 0, before writing and again before ship.** `gh pr view 13239 --json state,mergeCommit` and
`gh run list --workflow web-platform-release.yml --branch main`, then the `deploy` JOB conclusion of the newest run where
it was not skipped. If the exit condition of T1 already holds, write T1 as one closed, dated line and drop T7.

Load `soleur:architecture` for the two ADR amendments (additions, no in-place rewrite of decision text).

**T1, `key-rotation.md`, directly after the intro, before "Who may dispatch".** Blockquote, dated 2026-12-01:

> **Do not dispatch a rotation (2026-12-01, open).** No `rotate` of `key-rotate.yml` and no `rotate` or `converge` of
> `inngest-key-rotate.yml` while the fix in draft PR #13239 is not live. Since `383dc19865` (#13006, 2026-11-30) the
> `redeploy` job of both workflows loads the narrow deploy-channel credentials AFTER the applies, and that load fails on
> `main` with `cf-account-migration-state-unreadable reason=no-credentials-none` (measured in the release `deploy` job,
> runs 46533953858 and 46594851637, same loader call; no rotation has run since). On this route the new value would land
> and the run would end `rotated_redeploy_failed`; the usual "fresh `rotate`" would fail the same way. On the Inngest route
> the load dies before any script runs, so the notify job files `job_cancelled`; the scheduler would already hold the new
> key while the web containers hold the old one, and `converge` stops at the same load. `mode=plan` runs no redeploy and
> is not affected by this. **One exception:** when EVERY copy of a key is absent, the recovery `rotate` of the Verdicts
> table is still the next step (owner go and reviewer click unchanged): its apply does not use this load (by job binding;
> not run since `383dc19865`), its redeploy will fail, the run ends `rotated_redeploy_failed`, and a fresh `rotate` after
> the fix finishes it. Mixed copies get no exception (a rotate refuses them), and the merge hold below stays. No copy is
> known absent (last readings 2026-11-29, all present). **Ends when** the `deploy` JOB (not only the run: a run
> can be green with `deploy` skipped, e.g. 46604435718) of `web-platform-release.yml` concludes success at a head that
> contains that fix. Then strike this note with the run id.

**T2, dispatch order item 2, premise 1.** Replace "The first dev rotate is also the first test of two premises that
nothing has observed yet ..." with: premise 1 observed, the seven dev run ids (`rotate_ok`, `post-state copy dev:
present-changed`), and the dedicated Inngest route as two `rotate` plus `converge` pairs (41411331535 then 41461246883;
42208483875 then 42235554025, `copies_equal=true`), where the `random_id` was replaced by the earlier run's phase 1 and
not in the same apply. Limit: an outcome (the Doppler value changed, or equals the new one), not a plan-text trace.
Run logs expire, so this page and the ADRs are the durable copy. `value_unchanged` stays the detector. Premise 2
(`-replace` of an address absent from state plans a plain create): still unobserved; of the 34
dispatches to 2026-12-01, every pre-apply copy reading made (30) was `present`, and no interrupted rehearsal was found.

**T3, same item.** Delete "Exercise the second one with a deliberately interrupted dev rehearsal before any `_prd`
rotate." Write: not a precondition, and not what happened (prd-class rotations 42245887072, 42458872537 and 42250765131
ran without one). Residual: the recovery arm's create path is unobserved; its detector is `partial_absent_state`
(an apply that exits non-zero reports `apply_failed` first, a killed job `job_cancelled`), its remedy the recovery `rotate`
of the Verdicts table, which is itself the unobserved path. Do not stage an interruption: it leaves state half-applied on the
R2 backend, which has no lock and is shared with production.

**T3b, dispatch order items 1 and 4 (ruling C2).** Item 1: "that read is unverified until it runs" becomes: read in 30
pre-state readings since 2026-11-04 (first plan run 41885962147). Item 4: "the first `_prd`-class rotate exercises" becomes:
an egress rotate exercises; add that the first prd-class rotate was 42245887072 (2026-11-06), before any egress rotate. Do
not claim the egress chain completed: every egress rotate run concluded failure.

**T4, two lines.** In "The redeploy wait" and in the "redeploy poll skips workflows per file" residual, replace "the first
dev rehearsal settles it" with: still UNVERIFIED live; no run of `web-platform-release.yml`, `apply-deploy-pipeline-fix.yml`
or `apply-web-platform-infra.yml` overlapped any of the 16 `redeploy` jobs to 2026-11-29, so the rehearsals did not
exercise it. Each line settles only on its own overlap: the first on a release or pipeline-fix run whose swap job really
queues behind a `redeploy` job, the second on an `apply-web-platform-infra.yml` run in flight during the re-check.

**T5, "Environment split".** `redeploy` binds `deploy-channel` (verified in both workflows 2026-12-01, since
`383dc19865`); `guard` and `notify` bind no environment. Keep the 2026-11-08 "live-verified" date on the rest only.

**T6, residual "Dev-key rotations gain no pickup".** Append the #11927 ruling R6 (trigger, verdict name, committed
per-key column, never a dispatch input) and "not built; today every rotate redeploys".

**T7, `inngest-server.md`, "Key rotation" > "Who dispatches what", directly above the "The lines (the date in a confirm"
paragraph.** One dated blockquote: do not dispatch `rotate` or `converge` while the note at the top of
[key-rotation.md] is open; it ends when that note ends. The exit condition is not restated.

**T8, ADR-317.** One paragraph "Amendment (2026-12-01, Ref #11710, Ref #11927)" after the 2026-11-08 amendment, before
`## Consequences`, carrying: premise 1 observed and its limit, premise 2 not (supersedes the Consequences bullet "The dev
shakedown carries two unverified premises"); no interrupted rehearsal is a precondition, the residual and why none is
staged; the two "first dev rehearsal settles it" sentences of review round 2 are superseded, still unverified; `redeploy`
binds `deploy-channel`, superseding "the environment split is unchanged" of 2026-11-08; F7: the trio is job-ambient in
`redeploy` after the loader, including in Re-checks (which holds `GH_TOKEN`), the track step still holds no `GH_TOKEN`
and no Doppler token of its own, the job-level separation from `apply` stands, and "exactly one step" was already untrue
since the vector leg (#11920); the #11927 ruling under F3; the rotation hold pointing to the runbook note. Add a short
"(see Amendment 2026-12-01)" pointer at the 2026-11-08 environment sentence, F3, F7, the two "settles it" sentences and the Consequences bullet.

**T9, ADR-307.** `### 2026-12-01` under `## Amendments`: "Unverified at merge time" (a) is observed by outcome (the two
pairs above; phase 2 recreated the app secrets with the value of `random_id`s replaced in the earlier phase); (b) observed
by outcome (C3): two reboot POSTs. 42208483875 saw a new boot, `SERVING=yes`, `listener=1`. 41411331535 saw a new boot but
ended `host_not_serving` (`SERVING=unknown`) at 15 minutes; `converge` 41461246883, which sent no POST, read `SERVING=yes`
about six hours later. Whether that was the same boot was not traced, and LUKS is inferred from serving, not read. (c) and
(d) are not assessed here; `redeploy` binds `deploy-channel`, superseding the last sentence of 2026-11-08; both `rotate` and `converge`
are on hold per the runbook note. Pointer "(see 2026-12-01)" at (a), at (b), at the Consequences bullet "has never been rebooted"
and at the 2026-11-08 "bind no environment" sentence. Frontmatter `related` of ADR-307 and of
`key-rotation.md` gains 11710.

**Not done here, by ruling F-B2:** the stale header and step comments in `key-rotate.yml` and `inngest-key-rotate.yml`
("guard/redeploy/notify bind none", "no environment", "No deploy trio here"). Fold into the next PR that edits them. Follow-up
for the next edit of each file (Q10): see the F-B2 and Q10-r rows of `decision-challenges.md`. "What the owner's go must say" is fixed here. Also untouched: ADR-241, `tests/scripts/trio-baseline.tsv`, the Refusals and Verdicts tables.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-307 and ADR-317 (T8, T9) in this PR through `soleur:architecture`. No new ADR: no decision changes here; R6 is
recorded under F3 as "later".

### C4 views

No C4 edit. No actor, system, store or access edge changes: the `deploy-channel` migration updated `model.c4` in
`383dc19865` itself, and this PR only records it. `plugins/soleur/test/c4-count-parity.test.sh` was run on 2026-12-01: all pass.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; an operator or agent could follow a wrong rotation
  step, which the reviewer click on `key-rotate-approval` still stops.
- **If this leaks, the user's data is exposed via:** no vector; the text names run ids, verdicts and key names, no value.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** documentation that adds a hold and removes a false precondition changes no path
  that can reach a user, so it stays below `single-user incident`.

threshold: none, reason: only Markdown under knowledge-base/ changes and no runtime, workflow or credential path is touched.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Runbook warning first: do not dispatch key-rotate.yml or inngest-key-rotate.yml rotations while draft PR 13239 (session soleur-30) is not live." | T1, T7 | mapped |
| 2 | "premise 1 (-replace of a doppler_secret carrying ignore_changes=[value] recreates it with the new value when its random_id is replaced in the same apply) is observed." | T2, T8, T9 | mapped |
| 3 | "Premise 2 (-replace of an address absent from state plans a plain create) is still unobserved" | T2, T8 | mapped |
| 4 | "Drop it as a precondition; keep it as a named residual whose detector is partial_absent_state plus the recovery rotate" | T3, T8 | mapped |
| 5 | "Replace the \"first dev rehearsal settles it\" wording." | T4, T8 | mapped |
| 6 | "Environment split: redeploy now binds the deploy-channel environment ...; correct the runbook line and the matching ADR text." | T5, T8, T9 | mapped |
| 7 | "Record for #11927: ruled \"yes in principle, later\"" | T6, T8 | mapped |
| 8 | "Do NOT edit ADR-241 or tests/scripts/trio-baseline.tsv." | AC 2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| T1-T6, T8, T9 (`key-rotation.md`, ADR-317, ADR-307) | asks 1–7 | asked |
| T7 (`inngest-server.md`) | — | inferred — justification: the Inngest dispatch lines live on that page, so the warning of ask 1 is not seen without it (ruling F-A, with dissent) |
| T3b | — | inferred — justification: both sentences contradict the corrected item 2 on the same list (ruling C2) |
| T9 clause on (b) | — | inferred — justification: the amendment rewrites that list, and the cited runs contradict (b) (ruling C3) |
| T8 F7 sentence | — | inferred — justification: the same commit that moved the environment made F7 false, and an amendment silent on it would misstate the split of ask 6 (ruling F-B1) |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 5 (the fifth by ruling Q8) | Estimated changed lines: 130
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

1. [x] `git diff --name-only origin/main...HEAD` lists only the five files above (the fifth by ruling Q8) and
   `knowledge-base/project/{plans,specs,learnings}/` entries of this branch.
2. [x] That list contains neither `ADR-241-` nor `trio-baseline.tsv`, and nothing outside `knowledge-base/`.
3. [x] In `knowledge-base/engineering/operations/runbooks/key-rotation.md` (2 and 1 hits today): the closed note appears before `## Who may dispatch`; `grep -c 'first dev rehearsal settles'` and
   `grep -c 'deliberately interrupted'` print 0; the note names run 46677262892 (closed form).
4. [x] `key-rotation.md` no longer says `redeploy` binds no environment, and names `deploy-channel`.
5. [x] Every run id in the diff appears in the Premise Validation table above; 42208483875 is never cited without 42235554025.
6. [x] ADR diffs add lines only, except the lines that receive a "(see Amendment 2026-12-01)" / "(see 2026-12-01)"
   pointer (ADR-317: the 2026-11-08 environment sentence, F3, F7, the two "settles it" sentences, the Consequences bullet;
   ADR-307: (a), (b), the "never been rebooted" bullet, the 2026-11-08 environment sentence) and the `related:` lines. Review rulings added pointers at ADR-307 (c)
   and its Decision 4 (Q9).
7. [x] `inngest-server.md` diff: only the owner-go reboot sentence corrected (ruling Q10); T7 dropped with the closed form.
8. [x] `python3 scripts/lint-infra-no-human-steps.py <the five files>` exits 0 (regression guard, 0 today).
9. [x] `bash apps/web-platform/infra/key-rotate-workflow.test.sh` passes (runbook rows B22c-e).
10. [x] `rotate_ok_no_redeploy` is in prose only: `grep -c '^|.*rotate_ok_no_redeploy'
   knowledge-base/engineering/operations/runbooks/key-rotation.md` prints 0 (regression guard, 0 today).
11. [ ] The PR title, body and commits use `Ref #11710` and `Ref #11927` and no closing keyword; both issues stay open.
12. [ ] Phase 0 was re-run before ship and the committed note matches its result (exit condition: ruling Q1-r).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1-R6 (binding, from the brief) and F-A/F-B, C1-C3 (this session), in `decision-challenges.md`.
Product: no UI file. Legal, finance, marketing, sales, support, operations: no implication.

## Test Scenarios

The acceptance commands; there is no behaviour to test.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails
  `deepen-plan` Phase 4.6.
- The hold can end while this PR is open (PR #13239 is an incident fix). Shipping T1 in its open form after that would
  block rotations for no reason: Phase 0 runs twice.
