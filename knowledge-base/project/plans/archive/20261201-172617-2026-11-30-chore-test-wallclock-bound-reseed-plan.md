---
title: "chore(ci): re-seed test-umbrella wallclock-p90 bound after K12"
date: 2026-11-30
slug: test-wallclock-bound-reseed
branch: feat-one-shot-13104-test-wallclock-reseed
issue: 13104
lane: cross-domain
type: chore
priority: P3
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Plan: chore(ci): re-seed test-umbrella wallclock-p90 bound after K12

## Overview

Re-seed the existing `test` required-check row in
`scripts/required-check-wallclock-bounds.tsv` from the post-#12964 (K=12)
measurement window, record that measurement in the CI sharding runbook, and
keep the product diff scoped to that calibration. The structural follow-up in
#13104 — narrowing or splitting `test-webplat-mutations` — is explicitly out
of scope.

## Problem Statement

#12964 widened the light `test-scripts` matrix K=8→K=12 and re-priced the
shard tables. The `test` umbrella wall-clock bound was seeded before that
change at `3300` seconds for `pull_request` and `2820` seconds for
`merge_group` (55/47 minutes). Those bounds are now loose calibration, not a
useful regression ratchet: they still pass, but they would tolerate a large
post-K12 drift before firing.

The instrument of record is `scripts/watch-wallclock-p90-11774.sh`. It samples
the last 30 successful `ci.yml` runs per surface and computes nearest-rank
p50/p90 of `check.completed_at - run.created_at`; the check's own execution
is only a diagnostic because the required `test` job is an umbrella over its
`needs:` chain (`scripts/watch-wallclock-p90-11774.sh:5-30`, aggregation at
`:247-268`, breach test at `:290-294`).

Plan-time probe started 2026-11-30T11:11:32Z and reported at 2026-11-30T11:13:56Z:

```text
required-check population: 14 names (derived from scripts/required-checks.txt)
bound rows: 14
sampled runs: 60 (failed/empty check-runs reads: 0); qualifying samples: 830
flagged findings: 0

test  pull_request  n=30  p50=1691s  p90=2192s  duration_p90=4s  bound=3300s
test  merge_group   n=30  p50=1693s  p90=2091s  duration_p90=4s  bound=2820s
```

The sampled windows are entirely post-#12964: #12964 merged at
2026-11-27T22:53:24Z (`916fee0ec781b7194dc05e313d541b5789c8b11b`), while the
sampled windows run from 2026-11-28T20:59:13Z through
2026-11-30T09:49:43Z (`pull_request`) and from 2026-11-28T11:34:02Z through
2026-11-30T08:14:40Z (`merge_group`). The issue's precondition of at least
five post-K12 merge-queue runs is therefore exceeded: 30 per surface.

Per-sample census confirms the aggregate rather than relying on a single
run. Merge-queue `test` latencies sorted over the same 30 runs are:

```text
593, 627, 670, 699, 813, 987, 1424, 1463, 1557, 1577,
1581, 1625, 1627, 1675, 1693, 1702, 1719, 1729, 1735, 1753,
1784, 1826, 1863, 1878, 2033, 2048, 2091, 2127, 2176, 2356
```

Nearest-rank p90 is index `ceil(0.9 * 30) = 27`, hence 2091 seconds. The
pull-request census has the same shape and aggregate: p50 1691 seconds, p90
2192 seconds, maximum 2489 seconds over n=30.

## Proposed Solution

Apply the TSV header's seeding contract exactly: measured p90, rounded up to
the next minute, margin unchanged at `0.30`.

| surface | measured p90 | current bound | re-seeded bound | breach line at margin 0.30 |
|---|---:|---:|---:|---:|
| `pull_request` | 2192s | 3300s | **2220s** | 2886s |
| `merge_group` | 2091s | 2820s | **2100s** | 2730s |

The implementation is deliberately small:

1. Edit the existing `test` row in
   `scripts/required-check-wallclock-bounds.tsv` from
   `test<TAB>3300<TAB>2820<TAB>0.30` to
   `test<TAB>2220<TAB>2100<TAB>0.30`, preserving literal tab bytes and row
   position.
2. Add a dated `# ROW RE-SEED (test, #13104)` provenance comment in the TSV
   dated-notes header area immediately after the 2026-11-19 tenant row-seed
   block, recording the probe timestamp, sample sizes, p50/p90/duration_p90,
   zero failed reads, and the post-K12 window boundaries.
3. Append one dated `## Measured history` bullet in
   `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
   with the same measurement and the explicit scope boundary: this re-seed is
   calibration only; mutation-battery narrowing remains with #13104's
   follow-up text and is not implemented here.
4. Re-run the probe at commit time. If the re-measured p90 has moved, use the
   same method on the fresh measurement rather than forcing the plan-time
   numbers; if the probe cannot establish a measurement or shows a new
   failure signature, stop and re-triage instead of re-seeding.

## Technical Considerations

- **Seeding contract.** `scripts/required-check-wallclock-bounds.tsv:22-34`
  defines the method: last ~30 completed+success `ci.yml` runs per surface,
  p90 rounded up to the next minute, margin 0.30; tighten only after the
  measured p90 has held below the new value, and record measurements in the
  runbook. This plan follows that contract rather than inventing a new
  estimator.
- **Umbrella semantics.** `test` is an aggregator whose own execution is
  seconds (`duration_p90=4s`). Its latency is queue wait plus the serialized
  critical path through `test-webplat`, `test-webplat-mutations`, `test-bun`,
  `test-scripts`, `test-scripts-heavy`, `web-platform-build`,
  `encryption-posture`, and oracle-selection/index dependencies
  (`.github/workflows/ci.yml:2403-2410`). A bound on `test` is therefore a
  wall-clock pipeline-depth bound, not a test-runtime budget.
- **Why both columns.** The issue names the complete row (`3300/2820`) rather
  than only the merge-queue column, and both 30-run windows are post-K12.
  Re-seeding both surfaces is therefore the requested row calibration; the
  merge-group evidence is the trigger, not a restriction on the pull-request
  column. This is recorded in `decision-challenges.md`.
- **Observed distribution.** The fast end of the merge-queue distribution
  includes reduced/oracle-skipped runs, but p90 is still driven by the slower
  end. That mixture is the correct population for this instrument because it
  measures the wall clock a merge-queue entry actually experiences, not a
  hypothetical full-battery-only wall.
- **Critical-path context.** On the slowest sampled merge-queue runs, the
  terminal predecessor is sometimes `test-webplat-mutations
  (approval-guard1-mutation)` and sometimes a light `test-scripts` leg. For
  example, run 46205278169 ended with `test-scripts (2/12)` at 00:51:46Z and
  `test` at 00:51:52Z; run 46191893052 ended with `test-scripts (11/12)` at
  22:04:54Z and `test` at 22:04:58Z; run 46286354881 had
  `approval-guard1-mutation` end at 17:18:04Z but `test-scripts (11/12)` end
  later at 17:27:05Z. This does not refute #13104's mutation concern; it means
  this PR must not pretend the re-seed solves the critical-path problem.
- **No generator recipe transplant.** The runbook's “re-price one row from
  merge_group medians” recipe is for `scripts/suite-durations*.tsv` suite-cost
  rows. The wall-clock bounds TSV has its own seeding method and probe. This
  plan uses the wall-clock probe, not the shard-manifest generator.
- **No workflow or script behavior change.** The weekly watch reads the TSV on
  each invocation (`.github/workflows/wallclock-p90-watch.yml`); no workflow
  YAML, script, or CI topology changes here. The intentional effect is a
  tighter alert threshold: `test` breach lines move from 4290/3666 seconds to
  2886/2730 seconds.
- **Collision check.** `collision-precheck.sh 13104` reported only PR #13188,
  the draft PR for this same branch (`feat-one-shot-13104-test-wallclock-reseed`);
  no foreign run or duplicate implementation was found.

## Research Insights

### Premise Validation

- #13104 is OPEN, not closed by another PR; labels include `type/chore`,
  `domain/engineering`, `priority/p3-low`, `meta/machinery`.
- #12964 is MERGED at 2026-11-27T22:53:24Z; merge commit
  `916fee0ec781b7194dc05e313d541b5789c8b11b`.
- Referenced run 46075878148 is a successful `merge_group` CI run created
  2026-11-27T22:18:59Z and completed 22:53:01Z.
- `scripts/required-check-wallclock-bounds.tsv`,
  `scripts/watch-wallclock-p90-11774.sh`, and
  `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
  all exist on `origin/main`.
- The current `test` row is `3300/2820/0.30`, as the issue states.
- #11556 and #12905 remain OPEN; they are context, not scope.
- ADR corpus check: ADR-032 records prior umbrella re-seeding mechanics;
  ADR-276 keeps `merge_group` as the full-battery authority. Neither rejects
  a measured bound re-seed; this plan extends no architecture decision.

### Property List

1. The `test` wall-clock bound reflects the post-K12 measured population.
2. The point-in-time measurement and window boundaries are recorded in the
   runbook so the calibration can be audited after the rolling window moves.
3. The change remains a one-row calibration plus provenance/docs; it does not
   narrow mutation tests or alter CI topology.
4. A future regression toward the pre-K12 baseline (PR p90 3246s / MQ p90
   2803s, per the TSV header) becomes visible sooner: the new breach lines are
   2886/2730s versus 4290/3666s under the stale bounds.
5. No unrelated files or mechanisms are added.

### Cut List

| Mechanism | Property it would buy | Existing/cheaper coverage | Verdict |
|---|---|---|---|
| Reuse the suite-durations one-row generator recipe | Reprice suite-cost rows | Wrong table and wrong metric; wall-clock TSV has its own probe contract | CUT |
| Split or shrink `approval-guard1-mutation` in this PR | Reduce critical path | Structural work owned by the follow-up text in #13104; #12905 is adjacent tenant-integration narrowing context, not the mutation leg, and the user scoped this PR to re-seed only | CUT / descoped |
| Change watch semantics or add mode-aware bounds | More precise population separation | Not asked; current instrument intentionally measures experienced wall clock | CUT |
| Add new CI workflow or autonomous task | Enforce reseeding continuously | Existing weekly `wallclock-p90-watch` already ratchets bounds | CUT |

### Learnings applied

- `knowledge-base/project/learnings/2026-11-17-required-check-and-bounds-row-are-two-edits-no-gate-binds.md`:
  seed from measured p90 to the next minute, never from the epic target;
  preserve literal tabs; record provenance in the runbook.
- `knowledge-base/project/learnings/best-practices/2026-11-19-a-p90-breach-is-three-hypotheses-and-duration-p90-picks-one.md`:
  use the probe census and duration diagnostic before changing a bound; do
  not seed from max because margin is designed to absorb the tail.
- `knowledge-base/project/learnings/2026-10-18-a-bound-sized-from-one-contended-sample-was-1-12x-not-1-35x.md`:
  state the sample count and span behind any worst-case or bound claim.
- `knowledge-base/project/learnings/workflow-patterns/2026-10-31-shard-reprice-checkpoint-mechanics.md`:
  measure after the reshard lands, not before; the post-K12 window boundary is
  therefore part of the evidence.
- `knowledge-base/project/learnings/2026-09-25-matrix-k-cannot-split-an-atomic-suite.md`
  and `knowledge-base/project/learnings/2026-11-07-a-required-shard-on-its-timeout-edge-made-the-merge-queue-a-coin-flip.md`:
  K widening does not shrink an atomic critical-path suite, reinforcing that
  mutation narrowing is structural follow-up rather than part of a calibration edit.
- Prior sibling plans: merged oracle row (#12877) and tenant re-seed
  (`knowledge-base/project/plans/archive/20261127-204849-2026-11-19-fix-tenant-integration-required-bound-reseed-plan.md`)
  establish the exact TSV comment + runbook provenance shape.
- Required-reading pattern sweep: `knowledge-base/project/patterns/` has no
  page currently marked `required_reading: true`.

### Agent fan-out note

The planning harness has no native Task tool. Read-only Claude CLI
consultations substituted for the prescribed research fan-out. The
learnings-research pass returned the bound-reseed lessons above; the
functional-discovery pass found no applicable community overlap and recommended
keeping this repo-local. The repo-research pass timed out after 300 seconds, so
repo facts were verified inline with direct `gh`, `git`, and file reads. A prior
direct `devin -p` nested-agent probe produced no usable output and timed out.

## Research Reconciliation

The issue expected post-K12 measured values around a 26–28 minute
light-leg-bound wall. The measured `test` umbrella p90 is higher (34.9
minutes merge-queue, 36.5 minutes PR). That is consistent with the issue's own
exemplar whole-run wall of 34.0 minutes and with the TSV's queue-inclusive
metric; the 26–28 minute phrase was an estimate for a light-leg-bound world,
not the instrument definition. The re-seed must use the measured instrument of
record. It is additional evidence that the structural critical-path work
remains necessary and outside this PR.

## User-Brand Impact

- **If this lands broken, the user experiences:** no direct product-facing
  failure; the worst realistic outcome is noise or blindness in an internal
  CI ratchet, which can delay detection of merge-queue latency regression.
- **If this leaks, the user's [data / workflow / money] is exposed via:**
  no user data, secret, payment, or production surface; the diff is a CI
  calibration TSV and knowledge-base documentation.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal CI observability
  calibration only; even a wrong value is confined to workflow signal quality,
  not a user-visible incident.
- `threshold: none, reason: touches only CI observability data and internal
  docs, with no user-facing surface or regulated data`

## Observability

The watch itself is the observability surface; this change recalibrates one
of its inputs.

```yaml
liveness_signal:
  what: weekly wallclock-p90-watch report for required checks
  cadence: Fridays 09:07 UTC plus workflow_dispatch
  alert_target: operator digest section reading the standing wallclock tracker
  configured_in: .github/workflows/wallclock-p90-watch.yml
error_reporting:
  destination: standing tracker issue `ci-wallclock-p90: required-check wall-clock report`
  fail_loud: probe exits 1 on breach/unbound/unmeasured/unsampled and exits 3 on cannot-establish
failure_modes:
  - mode: malformed bounds row or wrong column count
    detection: probe exit 3 names the malformed row
    alert_route: red wallclock-p90-watch run and tracker report
  - mode: post-K12 wall-clock regression beyond margin
    detection: p90 greater than bound times 1.30
    alert_route: red weekly watch run plus drift comment on changed flagged set
logs:
  where: GitHub Actions logs for wallclock-p90-watch.yml and tracker body history
  retention: GitHub Actions retention window; tracker body rewritten each run
discoverability_test:
  command: "awk -F'\\t' '$1==\"test\" && NF==4 {c++} END{print c+0}' scripts/required-check-wallclock-bounds.tsv"
  expected_output: "1"
```

## Open Code-Review Overlap

None. Open `code-review` issues were queried with standalone `jq --arg` for
both planned file paths (`scripts/required-check-wallclock-bounds.tsv` and
`knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`);
no issue body contained either path. Open-PR search for the bounds TSV found
no competing PR besides this branch's empty draft #13188.

## Functional Overlap

No community artifact is expected to overlap this repo-local calibration:
the inputs are this repository's required-check population, GitHub check-run
association rules, committed TSV contract, and runbook provenance format.
The read-only functional-discovery consult is recorded in the agent fan-out
note; absent a contrary finding, no install is needed.

## Implementation Phases

### FR-1 — Re-seed the TSV row

Edit `scripts/required-check-wallclock-bounds.tsv`:

```text
test<TAB>2220<TAB>2100<TAB>0.30
```

Preserve literal tabs, exactly four columns, row order, and margin. Add a
`# ROW RE-SEED (test, #13104)` provenance comment in the dated-notes header
area immediately after the 2026-11-19 tenant row-seed block, with the
commit-time measurement values.

### FR-2 — Record measured history

Append one bullet to `## Measured history` in
`knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.
The bullet must include: probe timestamp; window boundaries; n/p50/p90/
duration_p90 per surface; zero failed check-run reads; re-seeded values
2220/2100; margin 0.30; and the scope boundary that mutation narrowing is not
part of the PR.

### FR-3 — Commit-time verification

Before committing, run:

```bash
( set +x; GH_TOKEN="$(gh auth token)" bash scripts/watch-wallclock-p90-11774.sh --print-report --dry-run )
```

Capture the output and require exit 0. The subshell and leading `set +x` are
load-bearing: they prevent a parent shell running under xtrace from printing
the expanded token before the probe starts; never paste the bare assignment
form into an xtrace shell. Assert: 14 required names, 14 bound rows,
zero failed/empty check-run reads, `test` present on both surfaces, and
no `::error::wallclock p90 breach` for `test`. If the fresh p90 is above the
planned seed but the population has the same healthy shape, that is the
window-roll arm rather than a failure: apply the same next-minute method to
the fresh measurement, update all values/provenance in the same commit, and
re-run the probe so the final committed bound is at or above the final
measured p90. If the probe cannot establish a measurement, has failed reads,
or shows a new failure signature, stop and re-triage instead of re-seeding.

### FR-4 — Focused validation

Run the probe's fixture suite and parser checks:

```bash
bash scripts/watch-wallclock-p90-11774.test.sh
awk -F'\t' '$1=="test"{print NF, $2, $3, $4}' scripts/required-check-wallclock-bounds.tsv
git diff --name-only origin/main...HEAD
```

The awk output must be `4 2220 2100 0.30` (or the commit-time re-measured
values if FR-3 legitimately moved them, with all docs updated consistently).

### FR-5 — PR hygiene

PR body references #13104 with `Ref #13104` because the issue also carries
the separate mutation-narrowing follow-up and must remain open after this
calibration PR. Reference #11556, #12964, and #12905 contextually; do not use
closing keywords for #13104, #12905, or the standing wall-clock tracker.
Include a `## Changelog` section for the release workflow and state plainly
that the watch alert threshold tightens.

## Files to Edit

| File | Change |
|---|---|
| `scripts/required-check-wallclock-bounds.tsv` | one `test` row re-seed plus dated provenance comment |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | one `## Measured history` bullet |

## Files to Create

None. Pipeline artifacts (`tasks.md`, `decision-challenges.md`, this plan)
are process artifacts, not product implementation files.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "#13104 implement the re-seed now that sufficient post-K12 merge_group CI runs have landed" | FR-1, FR-2, FR-3 | mapped |
| 2 | "scope the PR to the wallclock-bound re-seed" | Proposed Solution, FR-1–FR-5, Files to Edit | mapped |
| 3 | "Re-seed the `test` row in `scripts/required-check-wallclock-bounds.tsv`" [issue #13104] | FR-1 | mapped |
| 4 | "Use the one-row re-price recipe in `ci-test-scripts-sharding.md` (#13071) once 5+ post-K12 merge_group runs exist" [issue #13104] | Technical Considerations + FR-3 | descoped — justification: that recipe is for suite-duration tables; the wall-clock TSV has a different authoritative seeding method, and using the wrong generator would be incorrect |
| 5 | "evaluate whether approval-guard1-mutation splits or shrinks" [issue #13104] | — | descoped — justification: the operator scoped this PR to the wallclock-bound re-seed; structural mutation narrowing remains a separate follow-up |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| TSV row re-seed (FR-1) | "Re-seed the `test` row in `scripts/required-check-wallclock-bounds.tsv`" | asked |
| Runbook measured-history bullet (FR-2) | "implement the re-seed now that sufficient post-K12 merge_group CI runs have landed" | inferred — justification: the TSV header requires bound-moving measurements to be recorded in the runbook |
| Commit-time probe verification (FR-3) | "Use the one-row re-price recipe … once 5+ post-K12 merge_group runs exist" | inferred — justification: the wall-clock TSV header requires re-verification against the probe before committing a bound |
| Focused validation (FR-4) | "scope the PR to the wallclock-bound re-seed" | inferred — justification: validates the one-row calibration without expanding into CI topology work |
| PR-body hygiene (FR-5) | — | inferred — justification: release workflow requires `## Changelog`; issue-state truthfulness requires `Ref #13104` rather than a closing keyword because the mutation-narrowing follow-up remains open |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 2 | Estimated changed lines: ~25
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (row value).** `awk -F'\t' '$1=="test"{print NF, $2, $3, $4}' scripts/required-check-wallclock-bounds.tsv` prints `4 2220 2100 0.30` (or, only if FR-3 re-measurement legitimately moved the seeds, the fresh next-minute values with matching provenance everywhere).
- [ ] **AC-2 (tabs and shape).** The `test` row remains one line, exactly four tab-separated columns, first data row after the header, and all other data rows are byte-identical.
- [ ] **AC-3 (TSV provenance).** `grep -c 'ROW RE-SEED (test, #13104)' scripts/required-check-wallclock-bounds.tsv` is at least 1 and the block records the measurement date, n, p50, p90, duration_p90, failed-read count, and sample-window boundaries.
- [ ] **AC-4 (runbook provenance).** A `## Measured history` bullet containing `#13104` and `test` records the same measurements, window boundaries, seed values, and explicit mutation-scope boundary.
- [ ] **AC-5 (probe verification).** Post-edit `( set +x; GH_TOKEN="$(gh auth token)" bash scripts/watch-wallclock-p90-11774.sh --print-report --dry-run )` exits 0, reports 14 required names and 14 bound rows, completes with zero failed/empty check-run reads, emits no `::error::wallclock p90 breach` line for `test`, and shows `test` rows for both surfaces.
- [ ] **AC-6 (focused suite).** `bash scripts/watch-wallclock-p90-11774.test.sh` exits 0.
- [ ] **AC-7 (diff scope).** `git diff --name-only origin/main...HEAD` includes only `scripts/required-check-wallclock-bounds.tsv`, `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, `knowledge-base/project/plans/2026-11-30-chore-test-wallclock-bound-reseed-plan.md`, and files under `knowledge-base/project/specs/feat-one-shot-13104-test-wallclock-reseed/`.
- [ ] **AC-8 (issue hygiene).** PR body contains `## Changelog` and `Ref #13104` (never `Closes`/`Fixes`/`Resolves` for #13104), references #11556/#12964/#12905 contextually, and does not use a closing keyword for #12905 or the standing wallclock tracker.

## Test Scenarios

- **Unit / fixture:** Given synthetic bounds rows, when the wallclock probe
  parses them, then malformed rows still cannot-establish and valid rows
  aggregate as before — covered by `scripts/watch-wallclock-p90-11774.test.sh`.
- **Integration:** Given the edited committed TSV, when the real probe runs
  against GitHub, then `test` appears on both surfaces and no breach is
  emitted under the re-seeded bounds.
- **Regression invariant:** Given the pre-change tree, AC-1 fails because the
  row prints `4 3300 2820 0.30`; after the change it passes. This is a data-row
  value pin, not a behavioral test; AC-5 is the behavioral probe verification.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CI observability calibration only. No product, UX, marketing,
sales, legal, finance, support, or operations implications. No infrastructure
or production runtime surface changes.

### Product/UX Gate

Not applicable — no user-facing files or product surface. Mechanical UI scan
of Files to Edit/Create finds no UI-surface paths.

## Skipped Gates

- **GDPR/compliance:** skipped; no regulated-data surface, external processor,
  schema, migration, auth flow, API route, or artifact distribution surface.
- **IaC routing:** skipped; no infrastructure, secret, vendor, host, or
  persistent runtime process is introduced.
- **Architecture ADR/C4:** skipped; no ownership boundary, trust boundary,
  substrate, resolver, or architectural decision changes. The existing watch
  architecture is reused unchanged.
- **Encryption posture:** skipped; no persistent store or new network
  connection.
- **Guard contract:** skipped; no new guard, gate, lint, drift-check, or
  anti-vacuity control is created. The existing watch is only re-calibrated.
- **Task design:** skipped; no new autonomous-task surface.
- **Network-outage checklist:** skipped; the feature description does not
  match the network/SSH trigger patterns.
- **External research:** skipped; the authoritative measurement mechanism is
  repo-local and already specified by the TSV/runbook contract.

## Context

- Epic #11556 tracks the broader required-check wall-clock reduction goals.
- #12964 changed the population being measured; this PR recalibrates the
  ratchet after that change.
- #12905 and the mutation-critical-path note in #13104 remain separate
  structural work. This PR must not claim to improve the critical path.
- The wallclock tracker is a standing report and must not be closed.

## Sharp Edges

- Preserve literal tab bytes; validate with `awk -F'\t'`, not a whitespace-
  insensitive grep.
- Use `origin/main...HEAD` for diff scope so a moving main does not falsify
  the result.
- The probe command is slow and API-bound; redirect output to a file when
  polling rather than relying on a live shell tail.
- Do not seed from maximum observed latency. Seed from p90; the margin is
  the designed tail absorber.
- Do not silently reuse plan-time numbers if the probe window moves before
  commit; either re-measure and update all provenance consistently or stop.
- Do not close #12905 or the standing wallclock tracker.
- The diff-scope AC must include pipeline artifacts because those files are
  committed by the pipeline, not only the two implementation files.


## Deepen Pass

Recorded 2026-11-30. The planning harness has no native nested Task tool.
Read-only Claude CLI consultations substituted for the prescribed fan-out:
learnings research and functional discovery completed; repo research timed out
and was therefore verified inline; DHH, correctness/testing, simplicity,
developer-tooling, and CTO review lenses completed on a bounded retry. The
first higher-model review attempt timed out with no output.

### Gate verdicts

| Gate | Verdict |
|---|---|
| 4.4 Precedent-diff | PASS — the edit copies the uniform sibling shape `<name>\t<int>\t<int>\t0.30` and the dated `# ROW SEED` provenance form used by the merged oracle and tenant rows; no format or mechanism divergence |
| 4.45 verify-the-negative / self-audit | PASS — see below; negative claims are supported by positive measurements, not absence alone |
| 4.5 Network-outage | not triggered — no timeout/SSH/5xx network-outage remediation is being designed |
| 4.55 Downtime & Cutover | not triggered — TSV data row plus runbook documentation only; no production deploy or migration |
| 4.6 User-Brand Impact | PASS — section present, threshold `none`, sensitive-path scan negative, explicit reason present |
| 4.7 Observability | PASS — all five fields non-placeholder; discoverability command is a stable row-presence/count probe with expected output `1`, executed successfully pre-change |
| 4.8 PAT-shaped variable | PASS — no Terraform/Doppler credential or PAT-shaped variable introduced; `GH_TOKEN="$(gh auth token)"` is the watch script's existing runtime authentication pattern |
| 4.9 UI wireframe | not triggered — no UI-surface files |
| 4.10 Encryption posture | not triggered — no persistent store or new network connection |
| 4.11 Guard contract | not triggered — no new guard/gate/control; this recalibrates data consumed by an existing guard |
| 4.12 Scope check | PASS — exactly one `## Scope Check`; every user/issue ask is mapped, deferred text is explicitly descoped with justification, and the split assessment recommends a single PR |
| 4.13 Task design | not triggered — no autonomous-task surface |

### Claims re-verified live

- #13104 is OPEN and its body really contains two follow-ups: the bound
  re-seed and the separate mutation narrowing/splitting evaluation. This
  directly supports the `Ref #13104` ruling.
- #12964 is MERGED at 2026-11-27T22:53:24Z; the referenced run 46075878148
  is a successful merge_group run and the issue's whole-run wall is 34.0
  minutes.
- The current pre-change row was read as `test<TAB>3300<TAB>2820<TAB>0.30`;
  the TSV header records the pre-K12 baseline as PR p90 3246s / MQ p90 2803s.
- The instrument of record was rerun at 2026-11-30T11:11:32Z and completed
  at 11:13:56Z with exit 0: 14 required names, 14 bound rows, 60 sampled
  runs, 830 qualifying samples, 0 failed/empty check-run reads, and 0
  flagged findings. `test` measured PR n=30 p50=1691 p90=2192 duration_p90=4
  and MQ n=30 p50=1693 p90=2091 duration_p90=4.
- Window boundaries: PR oldest green sample 2026-11-28T20:59:13Z through
  latest green 2026-11-30T09:49:43Z; MQ 2026-11-28T11:34:02Z through
  2026-11-30T08:14:40Z.
- `technical-ruling-gate.sh` on the branch decision artifact exits 0 with 9
  rows examined.
- `scripts/watch-wallclock-p90-11774.test.sh` exists and exercises malformed,
  duplicate, whitespace-prefixed, unmeasured, breach, and parsing cases; the
  implementation runs it but does not modify the instrument.
- Open code-review overlap search found no open issue body naming either of
  the two implementation paths; no foreign duplicate PR was found.

### Verify-the-negative + self-audit

- "Not an aggregator execution regression" is positive evidence: umbrella
  duration_p90 is 4s on both surfaces while latency p90 is 2091/2192s.
- "Post-K12 population" is positive evidence: both windows start after the
  #12964 merge timestamp and contain n=30 per surface.
- "Mutation narrowing is out of scope" is positive evidence in the issue body:
  it is follow-up 2, whereas this operator-scoped PR implements follow-up 1.
- "No foreign duplicate" is positive evidence: collision precheck found only
  the pipeline's own empty draft PR #13188 on this same branch.
- Self-audit after edits: no product code, workflow YAML, scripts, or test
  fixtures were modified during planning; only the plan and branch spec
  artifacts exist in the worktree.

### Review disposition

Adopted mechanical findings: use `Ref #13104` rather than a closing keyword;
make provenance greps independent of a hard-coded date; require probe exit 0
and the 14/14 population counts; clarify the window-roll re-seed arm; unify
the TSV comment placement/name; state that the alert threshold intentionally
tightens; cite the pre-K12 baseline; and label AC-1 as a value pin rather than
a behavioral test.

Rejected or narrowed findings: deleting mandatory template sections was
rejected because the plan/deepen schema requires them; relaxing the final
commit-time check to only `p90 <= bound*1.30` was rejected because the TSV
header requires the final committed bound to be at or above the final measured
p90, with the same-commit re-seed arm handling normal window roll; adding a
new synthetic fixture or committing a full per-run census was rejected as
instrument/process expansion beyond this one-row calibration; asking the
operator to reconfirm the metric was rejected because the TSV header already
defines queue-inclusive wall clock as the instrument of record and the issue's
own exemplar whole-run wall (34.0 minutes) matches that definition.

### Precedent-diff detail

The row shape, margin, next-minute p90 seeding, dry-run verification, TSV
provenance block, runbook measured-history bullet, and same-commit drift arm
all follow the merged oracle row and tenant re-seed precedents. The only
intentional difference is issue hygiene: those precedents referenced a
standing tracker or fully bounded row issue, while #13104 contains a second
unimplemented follow-up and therefore remains open via `Ref` rather than
`Closes`.

## References

- Issue: #13104; epic #11556; #12905 as adjacent tenant-integration
  narrowing context (not the mutation leg); merged K12 PR #12964;
  documented suite-row recipe PR #13071.
- `scripts/required-check-wallclock-bounds.tsv` header seeding contract.
- `scripts/watch-wallclock-p90-11774.sh` metric, aggregation, and breach
  implementation.
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
  §The wall-clock ratchet and §Measured history.
- Sibling plans: oracle bound row (#12877) and tenant-integration re-seed.
