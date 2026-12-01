---
title: "ci: applicability classifier for test-webplat-mutations + approval-guard1 --rows re-price"
date: 2026-12-01
slug: ci-mutation-applicability-reprice
branch: feat-one-shot-12717-mutation-applicability
issue: 12717
lane: cross-domain
---

## Overview

Reduce pull-request wall-clock cost without weakening merge-queue authority by making the dedicated web-platform mutation battery job skip only diffs that cannot reach its mutation subjects, while keeping the job visibly green and explicit. Re-measure the dominant `approval-guard1-mutation` leg from current CI evidence before deciding whether row-level splitting is still justified.

This is a CI-correctness change, not a test-strength reduction. The skip is allowed only for a narrow, machine-checkable markdown-only shape; every uncertainty runs the full battery. The merge queue remains the full-battery authority.

## Problem Statement

#12654 moved the three web-platform mutation batteries onto dedicated `test-webplat-mutations` matrix legs. That fixed the duplicated vitest-shard cost, but `approval-guard1-mutation` remains above the ~20-minute internal goal; fresh review evidence qualifies that it was not the umbrella critical path in the sampled runs, so row-split benefit must be proven rather than assumed. The deferred `--rows` split was never re-priced against fresh evidence, and markdown-only pull requests still pay the whole mutation setup+battery cost in oracle-lane fallback shapes even though such a diff cannot reach the batteries' mutation subjects under the consumer-specific isolation proof.

## Solution Overview

1. Wire an in-job applicability classifier into `.github/workflows/ci.yml` `test-webplat-mutations` immediately after checkout and before all expensive setup.
2. Reuse `scripts/ci-shard-totality-classify.sh` unchanged as the judge, executed from `git show` of the base ref on pull requests. Its existing contract is exactly the required initial allowlist: `pull_request` only; non-empty well-formed `git diff --raw` rows; status A/M; new mode `100644`; markdown under `knowledge-base/` or root-level `*.md`; everything else runs.
3. Keep every matrix child present and green. On `run_battery=false`, emit a notice and a step-summary `SKIP webplat-mutations: markdown-only diff` record, then skip setup and battery steps. On `true`, run everything. Output other than exactly `true` or `false` fails the detect step; if the output is absent despite a successful detect step, the `!= 'false'` gates run rather than skip.
4. Add a focused fixture suite pinning the workflow wiring and classifier behavior required by #12717.
5. Amend ADR-276 and the classifier header because the existing classifier was written for a non-required job; this change reuses the same fail-closed reduction under a required umbrella while preserving merge-queue full authority.
6. Re-price `approval-guard1-mutation` from fresh green `merge_group` job evidence and, because it still exceeds the ~20 minute internal goal, file the `--rows` split follow-up rather than land a matrix-shape change inside this issue.

## Scope Check

### Ask Mapping

| Asked item (quote/paraphrase from #12717) | Plan item | Status |
|---|---|---|
| “in-job applicability classifier for `test-webplat-mutations`” | Sections Solution Overview, Implementation Steps 1-4; files `ci.yml`, classifier header, new fixture suite | mapped |
| “emitting `run_battery=true|false`” | Workflow detect step emits an exact boolean output consumed as the run gate | mapped |
| “matrix legs run batteries only on true, while the job remains green on safe skip” | `!= 'false'` step gates; explicit green skip record; no job-level removal | mapped |
| “base-sourced (`git show` from base ref), so a PR cannot weaken the judge” | Pull-request arm extracts `origin/${GITHUB_BASE_REF}:scripts/ci-shard-totality-classify.sh` into `$RUNNER_TEMP` before invoking it | mapped |
| “fail-closed allowlist, never denylist” | Existing classifier contract reused unchanged; fixture pins mutation/grammar failures to run | mapped |
| “markdown under `knowledge-base/` or root-level `*.md`” | Existing path allowlist is exactly those two shapes | mapped |
| “everything else runs … malformed grammar, empty diff, unknown argv, non-PR events” | Existing classifier event/mode/grammar/empty-diff contract plus fixture coverage | mapped |
| “skip must be explicit and green, with recorded `SKIP <reason>` notice” | New workflow skip-notice and step-summary wiring; fixture asserts both | mapped |
| “reuse/extension … only after parity-suite implications are checked” | Design chooses unchanged reuse; `## Design Decisions` records the parity analysis | mapped |
| “re-price deferred `approval-guard1-mutation --rows` split from fresh measurements” | `## Fresh Re-price` plus implementation confirmation step and follow-up filing | mapped |
| “if fresh re-price still leaves approval-guard1 over ~20 min … file or land split” | File split follow-up; do not land it because the same issue requires unchanged leg-count contract | mapped |
| “test aggregator conclusion and leg-count contract unchanged” | No matrix/needs/aggregator shape edits; only intra-job step gates | mapped |

### Plan-Item Provenance

| Plan item | Provenance |
|---|---|
| Reuse existing classifier unchanged | inferred — justified: it already implements the exact requested grammar and avoids widening the parity-pinned row-parse duplication |
| ADR-276 amendment | inferred — justified: the classifier header currently cautions against use outside a non-required job; using it under the required `test` umbrella is an architectural-scope extension that must be explicit |
| File rather than land `--rows` split | inferred — justified: fresh evidence satisfies the split threshold, but landing rows adds a matrix child and conflicts with the unchanged leg-count criterion |
| New focused wiring/fixture suite | inferred — justified: existing `ci-shard-totality-skip.test.sh` proves the generic classifier but does not pin the new `test-webplat-mutations` wiring or required issue-specific fixtures |

### Split Assessment

- Implementation files: 1 workflow edit, 1 classifier-header/comment edit, 1 new test file, 1 ADR amendment, 1 runbook measurement note; no product runtime files.
- Coupling: workflow wiring, fixture suite, and ADR amendment are one coherent correctness unit.
- Distinct user-visible/independently shippable outcomes: classifier skip (primary); `--rows` split follow-up filing (dependent measurement outcome, not implementation of split).
- Test scaffolding proportionate: one focused shell fixture suite plus existing suites.
- Blast radius: CI wall-clock and required-check semantics; moderate.
- Shared mutable surfaces: `.github/workflows/ci.yml`, ADR-276, CI runbook.
- Existing parallel work: no active adjacent issue found in the supplied context other than broad standing tracker #12755/epic #11556 and separate #12905/#13104.
- Recommendation: single PR. Splitting the ADR/test wiring from the workflow would leave unverifiable partial states.

## User-Brand Impact

- Target user: the solo founder/operator and future contributors waiting on required CI.
- Threshold: none, reason: the diff touches CI/test/architecture documentation only; it does not touch app server code, auth, payments, user data, deployment credentials, or production infra.
- Desired impact: shorter feedback on markdown-only pull requests and lower runner cost, with no reduction in merge-queue scrutiny.
- Negative impact if wrong: a false skip could let a mutation-relevant change merge with a green `test`; this is why the classifier is base-sourced, allowlist-only, mode-aware, and fail-closed on every uncertainty.
- Brand risk is bounded because merge queue, push, workflow_dispatch, and all non-allowlisted PR shapes run the full battery.

## Observability

liveness_signal:
  what: per-leg workflow notice `webplat-mutations run_battery=true|false` and, on a skip, step-summary line `SKIP webplat-mutations: markdown-only diff`
  where: GitHub Actions job log and step summary for each `test-webplat-mutations` matrix child
  consumer: operator reviewing a PR/run; CI wall-clock investigators
error_reporting:
  what: `::error::webplat-mutations classifier emitted invalid verdict` fails the detect step; git/base-classifier failure emits `::warning::` and falls back to running
  where: GitHub Actions annotations
failure_modes:
  - base classifier unavailable or unreadable -> warning plus `run_battery=true` -> full run
  - diff command fails, diff empty, malformed row, mode-irregular row, unknown event/argv -> full run or non-zero classifier failure; never silent skip
  - output other than exact `true`/`false` -> detect step exits non-zero
  - markdown-only skip -> every matrix child remains present and green with explicit skip record
logs:
  what: notice includes event name and verdict; skip reason names the markdown-only allowlist
  retention: GitHub Actions run logs/artifacts, 14-day artifact retention where applicable
discoverability_test:
  command: grep -F 'webplat-mutations run_battery=' .github/workflows/ci.yml
  expected_output: run_battery=
  rationale: fast static probe that the observable verdict surface is wired; the behavioral fixtures are in the test suite, not in a 15-second ship-time probe

## Domain Review

No domain leader applies: this change is CI/test infrastructure and architecture documentation, not product UI, sales, legal, finance, marketing, support, or operations policy. Architecture impact is handled through ADR-276 amendment; CI operational evidence is handled through the sharding runbook.

## Architecture Decision / C4 Impact

Architectural decision impact: yes, but as an amendment to existing ADR-276 rather than a new ADR. The amendment must state that classifier-driven green skips may be used inside a required umbrella member only when all of these hold: base-sourced judge, fail-closed allowlist, explicit green skip record, unchanged matrix child presence, and full battery on merge_group/push/workflow_dispatch/schedule/uncertainty.

C4 impact: none. Checked `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, and `spec.c4` for GitHub/Actions/CI/operator surfaces. This is an internal optimization of an already-modelled GitHub CI trust boundary; it adds no actor, system, external service, persistent store, network egress, or new production component.

## Design Decisions

### Classifier implementation shape

Decision: reuse `scripts/ci-shard-totality-classify.sh` unchanged.

Parity implications checked: `plugins/soleur/test/ci-shard-totality-skip.test.sh` pins one byte-identical `mode-aware-row-parse` block in each of the two existing sibling classifiers and includes probes against always-true/always-false behavior, malformed grammar, first-row handling, status/mode mutations, and a fixed three-arm path set. Creating a third copied classifier or extracting a shared library would expand or disturb that parity contract. Reuse leaves the parity surface unchanged while satisfying the identical initial allowlist. The implementation must not casually widen the classifier; any future widening requires a subject-reach proof covering every consumer.

Why not a shared lib: CI executes the judge from a base-ref `git show` copy, where helper libraries are not automatically present. Multi-file extraction would add failure modes without changing the decision logic.

### Subject-reach proof

`approval-guard1-mutation.test.sh` mutates application TypeScript/SQL/probe files named in its embedded table (`server/approval/*`, `server/git-*`, `server/push-branch.ts`, `server/ws-handler.ts`, `server/github-tools.ts`, `supabase/migrations/180_approval_request.sql`, and related app files). The other two batteries likewise mutate executable app/test surfaces. The consumer-specific reach boundary is structural rather than a broad claim that no suite anywhere reads markdown: the approval battery copies only `apps/web-platform`, does not link the live repository `knowledge-base/` into its sandbox, and exposes no repository-root `*.md` through that copy. Suites that exercise knowledge-base behavior synthesize their own fixture repositories. A diff limited to `knowledge-base/**/*.md` or root-level `*.md` therefore cannot alter mutation subjects, oracle input, the battery harness, dependencies, or workflow behavior. A shell script under `knowledge-base/`, unknown paths, binary/zero-hunk shapes, renames/deletes/typechanges, symlinks, exec bits, and mode-changing rows all run because they are outside the exact raw-row/mode/path allowlist.

### In-job rather than job-level skip

The job-level `if` and matrix composition are protected surfaces and the issue requires unchanged aggregator/leg-count semantics. Classification therefore happens after checkout inside every matrix child. This still saves Bun/Node setup, `npm ci`, likec4/bwrap installation, and the battery itself — the dominant cost — while leaving three green child check-runs in place.

### Fresh Re-price

Fresh green `merge_group` CI evidence collected 2026-12-01 (job start→completion seconds, including setup):

| run | approval-guard1 | destroy-ask | home-census |
|---|---:|---:|---:|
| 46740171780 | 1654 | 168 | 97 |
| 46734369507 | 1266 | 198 | 91 |
| 46727039510 | 1213 | 190 | 82 |
| 46721536853 | 1267 | 199 | 125 |
| 46713698951 | 1242 | 239 | 96 |
| 46705889131 | 1245 | 237 | 104 |
| 46692090730 | 1501 | 278 | 142 |

Sorted approval durations: 1213, 1242, 1245, 1266, 1267, 1501, 1654 seconds. Median = **1266 s (21.1 min)**; latest run = **1654 s (27.6 min)**. This is stale-evidence-refreshed confirmation, not reliance on the old 1493 s/27.7 min figures. Even after classifier savings, merge-group runs never skip, so the approval leg itself remains above the ~20 minute internal goal. The same fresh sample does **not** establish umbrella wall-clock benefit: approval finished before a longer `test-scripts` sibling in every sampled run, so the split follow-up must first validate critical-path benefit and duplicated fixed control/setup cost rather than assuming duration shortening equals umbrella savings. The issue's duration-based “file or land” fork is nevertheless satisfied by **filing the `--rows` split follow-up** with that validation explicit. Landing it here is rejected because a two-arm approval split adds a matrix child and violates the unchanged leg-count acceptance criterion unless a broader, separately reviewed leg-contract migration is undertaken.

Implementation-time confirmation: before filing, repeat the same jobs-API measurement over the newest green merge-group runs available then. File only if the median remains >1200 s or the latest critical-path evidence still names approval-guard1. If it no longer does, record the negative result in the PR and do not file a speculative split.

## Implementation Steps

1. Add `Classify webplat-mutations applicability` to `.github/workflows/ci.yml` immediately after checkout in `test-webplat-mutations`.
   - On `pull_request`, capture `git diff --raw --no-color --no-ext-diff --ignore-submodules=none origin/${GITHUB_BASE_REF}...$PR_HEAD_SHA`, where `PR_HEAD_SHA` is `github.event.pull_request.head.sha` and the object is validated with `git cat-file -e` before diffing and extract `git show origin/${GITHUB_BASE_REF}:scripts/ci-shard-totality-classify.sh` into `$RUNNER_TEMP`.
   - If either git operation fails, warning-log stderr plus shallow/base/head/uid diagnostics and force `RUN_BATTERY=true`.
   - Invoke the base-copy classifier with a here-string (not a pipe) and validate output is exactly `true` or `false`; anything else exits 1.
   - On every non-PR event constant-fold `RUN_BATTERY=true`; never invoke the checked-out candidate classifier there. `merge_group`, `push`, `workflow_dispatch`, `schedule`, and unknown events therefore run the full battery structurally.
   - Emit `run_battery=true|false` and a notice naming `webplat-mutations`.
2. Add `Record webplat-mutations skip verdict` gated on `run_battery == 'false'` that emits `::notice::SKIP webplat-mutations: markdown-only diff` and writes the same `SKIP ...` line to `$GITHUB_STEP_SUMMARY`.
3. Gate every expensive setup step and `Run mutation battery` with `steps.detect.outputs.run_battery != 'false'`. Use `!= 'false'` so absent/unexpected output runs, never skips.
4. Update the job comment to document the classifier and why leg count/aggregator shape are unchanged.
5. Update `scripts/ci-shard-totality-classify.sh` comments only: name the second consumer, state that the same narrow markdown-only proof covers the mutation batteries, and strengthen the warning that any widening must be re-proven across consumers. Do not alter executable logic or the `mode-aware-row-parse` block.
6. Amend ADR-276 with the required-umbrella-member conditions listed above; do not weaken merge_group authority.
7. Create `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`.
   - Extract the `test-webplat-mutations` job block and assert checkout precedes detect, detect precedes setup, base-copy `git show` is used, output validation exists, skip notice/summary exist, and setup+battery steps are gated with `!= 'false'`.
   - Run the classifier against fixtures: markdown-only KB/root rows -> false; mixed markdown+app row -> true; shell script under `knowledge-base/` -> true; unknown non-markdown path -> true; empty diff -> true; malformed raw row -> true; first-row malformed -> true; deletion/rename/typechange/C-quoted path -> true; mode irregularity (`100755`, symlink `120000`, mode-changing M, add with non-null old mode) -> true; non-PR events -> true; unknown/missing argv -> non-zero.
   - Include always-true/always-false anti-vacuity probes: at least one fixture must yield true and at least one must yield false.
   - Assert all three matrix batteries remain listed exactly once and no `rows:` matrix key is introduced by this PR.
8. Run focused validation locally: new suite, `ci-shard-totality-skip.test.sh`, `test-all-webplat-gate.test.sh`, `ci-test-aggregator-diagnosis.test.sh`, `ci-push-dedupe.test.sh`, `ci-draft-light.test.sh`, and relevant workflow-shape guards. Never edit a running battery file.
9. Repeat the fresh approval measurement with the jobs API, record run IDs and values in the PR body/runbook note, and either file the `--rows` split follow-up or record why the threshold is no longer met.
10. If filing the split follow-up, include: current 374-row table, median/latest measurements, the arm-split checklist (`DECLARED_TOTAL`, `rows-range.sh`, registrations/relevance/edges/guards/regen), and the explicit leg-count migration surfaces (`EXPECTED_LEGS`, aggregator census, workflow mirrors). Do not implement it in this PR.
11. Validate live behavior after merge/first use: a markdown-only PR shows green explicit skips; mixed/empty-diff or non-PR events run full. This PR itself is non-markdown and therefore must run full batteries.
12. Use `Ref #13104` unless that issue's follow-up 2 is independently satisfied; do not close #13104, #12755, or epic #11556. Do not alter `scripts/required-check-wallclock-bounds.tsv` unless fresh evidence proves the row wrong.

## Files to Edit

- `.github/workflows/ci.yml` — add detect/skip steps and step gates in `test-webplat-mutations` only.
- `scripts/ci-shard-totality-classify.sh` — comments/header only; no executable behavior change.
- `knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md` — amendment for required-umbrella use.
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — append the fresh measurement/re-price note after implementation confirmation.

## Files to Create

- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` — wiring and fixture guard.

## Acceptance Criteria

1. A markdown-only PR touching only root `*.md` and/or `knowledge-base/**/*.md` produces green `test-webplat-mutations` matrix children with explicit `SKIP webplat-mutations: markdown-only diff` notices/step summaries and does not run setup or battery steps.
2. A mixed PR containing markdown plus any non-allowlisted path runs all batteries normally.
3. Empty diff, malformed raw rows, unknown argv/event, mode-irregular rows, deletion/rename/typechange/C-quoted rows, shell scripts under `knowledge-base/`, and unknown paths all run or fail closed, never silently skip.
4. `merge_group`, `push`, `workflow_dispatch`, and `schedule` run all batteries.
5. The `test` aggregator conclusion contract and expected matrix-leg count are unchanged for both applicable and skip arms; oracle-selection, push-dedupe, and draft-light wiring are unchanged.
6. The classifier executed for PRs is the base-ref `git show` copy; candidate-tree edits cannot weaken the verdict for their own PR.
7. Classifier output is validated as exactly `true` or `false`; invalid output fails the detect step, and missing output causes battery execution rather than a skip.
8. Fixture coverage includes doc-only skip, script-row-under-`knowledge-base/` run, unknown path run, mode-irregular row run, non-PR run, and broken argv non-zero, plus anti-vacuity true/false probes.
9. Fresh `approval-guard1` measurements and run IDs are recorded. If the implementation-time confirmation remains over ~20 minutes, a `--rows` split follow-up is filed with the full arm-split checklist; otherwise the negative evidence is recorded.
10. `scripts/required-check-wallclock-bounds.tsv` is not reseeded in this work absent fresh evidence proving the row wrong.

## Test Scenarios

```gherkin
Scenario: markdown-only pull request skips visibly
  Given a pull_request diff containing only well-formed A/M 100644 rows for knowledge-base/a.md and README.md
  When the detect step feeds those raw rows to the base classifier with a here-string
  Then the output is exactly false
  And setup and battery steps are skipped
  And the job remains green with a SKIP step-summary record

Scenario: mixed pull request runs fully
  Given a pull_request diff containing knowledge-base/a.md plus apps/web-platform/server/approval/gate.ts
  When the classifier evaluates it
  Then the output is true and every battery setup/run step is eligible

Scenario: merge queue never skips
  Given event_name is merge_group
  When the detect step evaluates the event
  Then the verdict is constant true without executing candidate-controlled classifier code

Scenario: malformed input fails closed
  Given a raw diff whose first row is malformed or mode-irregular
  When the classifier evaluates it
  Then the verdict is true
  And no silent skip is recorded
```

## Guard Contract

### Guard: webplat mutation applicability is explicit, base-sourced, and fail-closed

**Property.** No diff outside the exact markdown-only allowlist can skip the mutation batteries; no skip is silent; no candidate tree controls its own judge; no matrix child disappears.

**Assembly.** The property is produced structurally by one chokepoint chain in `test-webplat-mutations`: checkout -> base-ref classifier extraction/diff capture -> exact Boolean validation -> `run_battery` output -> `!= 'false'` gates on every expensive/battery step -> explicit skip recorder. The fixture suite derives its assertions from that chain rather than grepping incidental line order elsewhere in the workflow.

**Mutation matrix.**

| # | Mutation | Must |
|---|---|---|
| 1 | Invoke `scripts/ci-shard-totality-classify.sh` from the candidate checkout instead of the `$RUNNER_TEMP` base copy | RED — base-sourced wiring assertion fails. |
| 2 | Change the battery gate from `!= 'false'` to `== 'true'` | RED — fail-closed gate assertion fails. |
| 3 | Move detect after setup or battery | RED — ordering assertion fails. |
| 4 | Remove the step-summary `SKIP webplat-mutations:` line | RED — explicit-skip assertion fails. |
| 5 | Accept a shell script under `knowledge-base/` as skippable | RED — script-row fixture fails. |
| 6 | Accept `100755` or symlink mode as skippable | RED — mode-irregular fixture fails. |
| 7 | Emit false on `merge_group` | RED — non-PR fixture fails. |
| 8 | Treat unknown argv as a skip | RED — broken-argv non-zero fixture fails. |

**Harness rows:** the suite must include positive controls (a doc-only fixture can emit false and a mixed fixture can emit true), a wiring control (the real workflow block parses), and mutation execution or fixture equivalents proving the guard is not vacuous.

## Risks & Mitigations

- **False skip.** Mitigated by base-ref execution, exact raw-row grammar, A/M+100644 mode gate, narrow path allowlist, empty/malformed fail-closed behavior, fixture mutations, and merge-queue full authority.
- **No actual savings because detection is too late.** Mitigated by placing detect before Bun/Node/npm/likec4/bwrap setup; checkout remains necessary for diff evidence.
- **Leg-count drift.** Mitigated by no job-level `if`, no matrix shape change, and explicit fixture assertion that all three batteries remain listed once. The `--rows` split is filed separately precisely because it changes this shape.
- **Hidden coupling from reusing shard classifier.** Mitigated by header documentation and ADR amendment requiring all-consumer reach proof before widening. Reuse is preferable to a third parity-pinned copy for this iteration.
- **Re-price misuse of stale evidence.** Mitigated by recording fresh run IDs and implementation-time reconfirmation; suite-timings artifacts are not applicable to these direct battery jobs, so jobs-API durations are the honest measurement source.
- **Aggregator ambiguity.** Mitigated by unchanged matrix child presence and green skip; no whole leg is skipped as a failed/absent status.

## Validation Commands

- `bash plugins/soleur/test/ci-webplat-mutations-skip.test.sh`
- `bash plugins/soleur/test/ci-shard-totality-skip.test.sh`
- `bash scripts/test-all-webplat-gate.test.sh`
- `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`
- `bash scripts/ci-push-dedupe.test.sh` if present/registered, plus `ci-draft-light` shape tests
- workflow YAML parse/lint surfaces used by the repo
- targeted grep for all `test-webplat-mutations` mirrors before/after edit

## Enhancement Summary

**Deepened on:** 2026-12-01  
**Sections enhanced:** classifier shape, workflow ordering, re-price, observability, guard contract, acceptance criteria  
**Research agents used:** constrained local deepen pass (no parallel subagent capacity in this planning session); deepen gates were applied directly against the plan.

### Key Improvements

1. Rejected creating a third parity-pinned classifier copy in favor of unchanged reuse of the existing exact-contract judge.
2. Identified the classifier's own warning about non-required contexts and converted that into a required ADR-276 amendment rather than an accidental scope expansion.
3. Replaced stale historical timing assumptions with fresh 2026-12-01 merge-group measurements: approval median 1266 s, latest 1654 s.
4. Chose filing rather than landing `--rows` because the split conflicts with the unchanged leg-count acceptance criterion.

### New Considerations Discovered

- These mutation jobs do not emit `suite-timings-*` artifacts because they invoke batteries directly; the honest fresh measurement source is the jobs API start/completion duration.
- A `--rows` implementation is non-trivial: `approval-guard1-mutation.test.sh` currently accepts only `--only`, `--list`, and `--check-anchors`; assuming `--rows` exists would repeat a known planning mistake.
- Never edit a battery file while a `--rows` arm is executing; bash lazy-reads running files (prior rows-arm learning).

### Research Insights

**Best practices applied:** fail-closed allowlist over denylist; base-sourced judge; explicit green skip rather than absent check; measurement from the run's own evidence before attributing overhead; matrix/aggregator surfaces changed only deliberately.

**Performance considerations:** checkout remains fixed cost, but setup and the battery dominate. Fresh approval durations are ~20.2-27.6 minutes versus ~1.4-4.6 minutes for the other mutation legs, so approval remains the only candidate for row splitting. The ordinary markdown-only population is often already skipped at job level by the active oracle lane; the incremental saving of this in-job classifier is therefore concentrated in oracle fallback cases (lane off/error, rerun shape, fork/disqualified oracle input), where the job still starts but the diff cannot reach mutation subjects. Diagrams markdown is not an exception for these mutation consumers: the oracle lane's diagrams carve-out exists because diagrams feed the web-platform runtime surface, while the mutation batteries' proof is narrower and mechanical: no direct live-markdown copy/link, post-population sandbox refusal, and a fail-closed census of judge-file import closure and harness markdown access.

**Edge cases incorporated:** empty diffs, zero-hunk/binary shapes, C-quoted paths, malformed first rows, unknown events/argv, added symlinks, exec-bit markdown, mode-changing modifications, deletion/rename/typechange rows, shallow/base-ref resolution failure, and absent classifier output.

## Ship Dependencies

None beyond normal CI review. The implementation-time technical rows were resolved by the CTO batch recorded in `decision-challenges.md`; review-time security corrections are dispositioned in the same artifact before ship rather than left as operator questions.
