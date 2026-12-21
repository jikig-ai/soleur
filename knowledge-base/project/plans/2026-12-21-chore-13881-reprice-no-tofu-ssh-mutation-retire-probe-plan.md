---
title: "ci(#13881): re-price tests/scripts/no-tofu-ssh-mutation to its measured merge_group median and retire the #13881 runtime probe"
type: chore
date: 2026-12-21
slug: chore-13881-reprice-no-tofu-ssh-mutation-retire-probe
branch: feat-one-shot-13881-reprice-no-tofu-ssh-mutation
issue: 13881
closes: 13881
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# ci(#13881): re-price `tests/scripts/no-tofu-ssh-mutation` and retire its runtime probe

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). There is no `spec.md` for this branch.

## Enhancement Summary

**Deepened on:** 2026-12-21. **Mode:** proportionate. This is a mechanical CI-manifest change, the brief
asked for a minimal plan, and #14474 set the precedent, so the 40-agent fan-out was skipped. The plan had
already been checked by three agents:

- The CTO ruled on Q1-Q5.
- architecture-strategist replayed Phases 1-2 in a throwaway sandbox, including the exact generator
  stdout, the empty manifest diff and leg 7 at ~1196081 ms.
- code-simplicity-reviewer read it for scope.

**Halt gates (run mechanically on this file):**

- 4.6 User-Brand Impact: pass. The threshold is `none`, and no Files to Edit path matches the
  sensitive-path regex (only `scripts/*.tsv` and `scripts/test-all.sh`).
- 4.7 Observability: pass. All 5 fields are present.
  - `plugins/soleur/skills/preflight/scripts/probe-verb-gate.sh` exits 0 on the command (`grep`).
  - The suite-shape regex does not match.
  - `expected_output` is the single literal token `measured`.
  - On today's tree the command prints nothing and exits 1. On a re-priced row it prints the row.
- 4.8 PAT-shaped variables: none.
- 4.12 Scope Check: one unfenced section, one `Recommendation:` line, no `status: BLOCKED`.
- Skipped because they did not trigger: 4.5 (no SSH/network symptom), 4.55 (no downtime-inducing
  operation), 4.9 (no UI surface), 4.10 (no store or connection), 4.11 (no guard added; one probe is
  deleted), 4.13 (no new autonomous task; one is retired).

**Citations verified live (2026-12-21):**

| Citation | Live check |
|---|---|
| PR #14184 | MERGED 2026-12-14T23:31:25Z, `5f20cf00d1` on main |
| PR #14474 | `15491addc9`, an ancestor of `origin/main` |
| #13881 | OPEN |
| #14478 | OPEN |
| #14480 | OPEN |
| #7942 | OPEN |
| #11556 | OPEN |
| #14348 | CLOSED, not touched |
| #14252 | OPEN, not touched |
| #14502 | OPEN draft; this branch's own PR |
| ADR-242 | Its `## Amendment — 2026-11-26 (#12780)` is the one-row re-price sanction the runbook cites |
| ADR-313 | `ADR-313-rows-arm-letter-suffix-convention.md` exists |
| Labels `follow-through`, `needs-attention` | Both already on #13881, so both exist |

**Key improvements over the first draft (from plan review):**

1. The legs-table readers are added to the consumer set. Phase 1 edits `suite-shard-legs.tsv`, which a
   `suite-durations` grep alone misses.
2. Phase 1 step 3 and Phase 2 step 4 quote the replayed stdout exactly: `1 no longer registered`, `-1 stale
   row(s)`, `already in parity — untouched`, and an empty manifest diff.
3. AC1 also checks for a leftover `# #13881:` runner comment. AC3's `growth-acked` check no longer exits 1
   on a pass.
4. A census by opaque ID (`git grep 13881`) confirms that the four other hits are provenance comments on
   the runtime fix and stay.

## Overview

PR #14184 (merged 2026-12-14T23:31:25Z) cut the runtime of `tests/scripts/no-tofu-ssh-mutation`. The
enrolled follow-through probe `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` now passes
its timing half and stops on its pricing half. `scripts/suite-durations.tsv` still records the suite at
`337702 measured`, so the probe exits 5 (ACTION REQUIRED) on every sweeper run, and the sweeper has put
`needs-attention` on #13881.

This PR does what the probe asks and then retires it, following PR #14474 (#14159 PR 2, `15491addc9`):

1. Re-price the one row (`tests/scripts/no-tofu-ssh-mutation`) to the work-time `merge_group` median.
   Use the ADR-242 one-row recipe in the runbook (`ci-test-scripts-sharding.md` § "Re-price one row from
   merge_group medians"), steps 1-5.
2. Delete the probe's five footprint sites, the list printed in its own `RETIREMENT:` header.
3. Remove the `follow-through` and `needs-attention` labels from #13881. `Closes #13881` in the PR body
   closes the issue at merge.

Every value moves down. No leg is repacked, and no exemption ledger row changes, because the suite never
had an exemption.

## Plan Review (2026-12-21)

There were two seats: code-simplicity-reviewer and architecture-strategist. The architecture seat replayed
Phases 1-2 in a throwaway sandbox.

| Finding | Class | Disposition |
|---|---|---|
| Legs-table readers missing from the consumer set (arch 1) | mechanical | Applied: new "Consumers of the legs table" subsection; Phase 2 step 5 and AC4 cover it |
| Phase 1 step 3 stdout not quoted exactly (arch 2) | mechanical | Applied: the replayed stdout is quoted |
| AC1 cannot see a leftover `# #13881:` comment (arch 3) | mechanical | Applied |
| `grep -c growth-acked` exits 1 on 0 (arch 4) | mechanical | Applied: `! … \| grep -q` |
| Phase 2 step 4 promised header churn that does not occur (arch 6) | mechanical | Applied: the manifest diff is empty |
| "Phases 1 and 2 can share one commit" is ambiguous against ACs naming commit B (simp 3) | mechanical | Applied: two commits |
| `expected_output: "measured"` vs the whole-line `grep -o` output (simp 1, arch 5) | mechanical | Not applied. preflight Check 10 substring-matches `expected_output` tokens against stdout. The whole printed row contains `measured`, and on a stale table the command prints nothing (rc 1), so the probe already discriminates |
| AC7 duplicates AC2 (simp 2) | taste | Kept. AC7 is the network-free form of the probe's predicate, and it proves the discoverability command |
| Drop the #14478 comment (simp 4) | taste | Kept. CTO Q4 asked for the note |
| Drop the Sharp-Edges User-Brand bullet (simp 5) | taste | Kept. plan Phase 2.6 step 4 mandates it |

## Research Insights

### Premise Validation

- **#13881**: OPEN. Labels: `follow-through`, `needs-attention`, `priority/p2-medium`, `type/chore`,
  `domain/engineering`, `meta/machinery`. The body's directive is
  `script=scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh earliest=2026-12-14T18:06:22Z secrets=GH_TOKEN`.
- **PR #14184**: MERGED 2026-12-14T23:31:25Z. That timestamp is the probe's effective cutoff.
- **Probe run locally on 2026-12-21** (`GH_TOKEN=$(gh auth token) SOLEUR_FT_EARLIEST=2026-12-14T18:06:22Z bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`). It exited `rc=5` and printed:

  > ACTION REQUIRED: 5 post-merge merge_group runs passed (median=39252ms <= 180000ms, max=60538ms < 300000ms; runs: 50826401161=60538ms, 50812206160=38737ms, 50800631928=55967ms, 50791687245=39158ms, 50780370109=39252ms), but scripts/suite-durations.tsv still records tests/scripts/no-tofu-ssh-mutation=337702ms (measured). Reprice via ADR-242: python3 scripts/regenerate-shard-manifest.py --runs 5 --write (or update tests/scripts/no-tofu-ssh-mutation to 39252 measured and run python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --write).

  The brief quoted ~44272 ms. The 5-run window has moved since then: it is 39252 today and will differ again
  at work time. Both values are far under the probe's 180000 ms bar.
- **Committed rows** (`origin/main` at `15491addc9`):
  - `scripts/suite-durations.tsv`: `tests/scripts/no-tofu-ssh-mutation	337702	measured` and
    `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881	1746	floor`.
  - `scripts/suite-shard-legs.tsv`: the target is on leg `7`, the probe on leg `6`.
  - `scripts/test-all.sh`: the probe is registered at the
    `run_suite "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881"` line, with a `# #13881:` comment
    line above it.
  - Neither label is in `scripts/suite-durations-heavy.tsv` or `scripts/suite-shard-legs-heavy.tsv`, so
    this is a light-table-only change.
  - Neither label is in `scripts/suite-weight-exemptions.tsv`.
- **#14478** (full re-price blocked by the G1 drift gate on 6 unrelated rows) is OPEN. A full
  `--runs 5 --write` regen would be refused, so the one-row recipe is the only sanctioned path (CTO Q1).
- **Collision pre-check**: `collision-precheck.sh 13881` reported PR #14502. That PR is this branch's own
  auto-created draft (`headRefName` = this branch, no files), so it is not a collision.
- **Constraint check**: #14348 (CLOSED, tunnel-connector-drift) and #14252 (OPEN, `SOLEUR_TEST_JOBS=2`)
  are not touched. No file of theirs appears in Files to Edit.

### Probe footprint census (`git grep -n no-tofu-ssh-mutation-runtime`, knowledge-base excluded)

| Site | Disposition |
|---|---|
| `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` (350 lines) | delete |
| `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` (600 lines) | delete |
| `scripts/test-all.sh` `# #13881: post-merge 5-run …` comment + `run_suite "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881" …` | delete both lines |
| `scripts/suite-durations.tsv` row `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881	1746	floor` | dropped by the step-4 incremental regen (`-1 stale row(s)`) |
| `scripts/suite-shard-legs.tsv` row `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881	6` | dropped by the same regen (`1 no longer registered`) |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` "117 -> 118" ledger comment | **leave** (CTO Q5). It is a dated ledger entry for an archived plan. The same file already names 4 deleted probes. |

A census by the opaque ID (`git grep -n 13881 -- ':!knowledge-base'`) finds four more hits. They are
provenance comments on the runtime fix itself, not references to the probe:
`.github/workflows/ci.yml` (the ripgrep pin), `.github/workflows/main-health-monitor.yml`,
`tests/scripts/test-no-tofu-ssh-mutation.sh` and `tests/scripts/test-no-tofu-ssh.sh`. All four stay as
they are. `scripts/lib/test-affected-paths.sh` names the target suite, not the probe.

### Consumers of the durations table (`git grep -l 'suite-durations' -- '*.test.sh'`, 16 files)

These are the step-5 verification set. The 15 listed below remain after the probe's own `.test.sh` is deleted:
`plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh`, `plugins/soleur/test/pr-overlap-preflight.test.sh`,
`plugins/soleur/test/regenerate-shard-manifest.test.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`,
`plugins/soleur/test/test-pyramid-fixtures.test.sh`, `scripts/ci-oracle-lane.test.sh`,
`scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, `scripts/followthroughs/registry-clientip-alert-7530.test.sh`,
`scripts/pre-push-ratchet-lane.test.sh`, `scripts/secret-scan-smoke-gate.test.sh`, `scripts/test-all-affected.test.sh`,
`scripts/test-all-corpus-weight-budget.test.sh`, `scripts/test-all-fast-tier-budget.test.sh`,
`scripts/test-all-weight-drift.test.sh`, `scripts/workflow-consumer-suites.test.sh`.

### Consumers of the legs table

Phase 1 also changes `scripts/suite-shard-legs.tsv`. `git grep -lE 'suite-shard-legs|suite-durations' -- '*test*.sh'`
adds these readers that do not name the durations table: `plugins/soleur/test/scripts-shard-totality.test.sh`,
`plugins/soleur/test/ci-shard-totality-skip.test.sh`, `plugins/soleur/test/main-health-monitor-workflow.test.sh`,
`scripts/followthroughs/ci-leg-balance-9232.test.sh`, `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`,
`scripts/test-all-pr-battery-gate.test.sh`. Two more matches are not suites:
`scripts/lib/test-relevance-paths.sh`, and `plugins/soleur/test/scripts-shard-totality-mutations.sh`, which
runs through its parent. The `apps/web-platform/infra/*` matches read the separate infra table, so they are
out of scope. `scripts/watch-shard-balance-11564.test.sh` is also run, because it is the drift watch the
Observability block cites.

No consumer pins `337702`, so `git grep -n 337702 -- ':!knowledge-base'` hits only the table row. A
consumer can still pin a sum of several rows, which no grep for the old value finds. The learning
(`2026-12-21-a-test-pin-copied-from-a-priced-table-…`) is why every consumer is run, not grepped.
`pr-battery-gate-saving-9323.test.sh` was converted to a derived oracle in #14474. Its gated set is
`scripts/test-all-affected-*`, which does not include this label, but the suite still runs.

### Derived expectations (plan time; recompute at work time)

- Leg 7 committed weight goes from ~1494531 to ~1196081 ms, inside the current 850509..1730162 leg range. (Review PAT-1: 1730162 was leg 6 before the probe row was removed; at the PR head the upper bound is 1728416. The conclusion holds.)
  No leg gate asserts spread (`grep -i spread` on the manifest and corpus suites is empty). Not repacked (CTO Q4).
- `default-weight-ms` stays `1740`. The median of the 847 `measured` rows is 1740 both before and after.
  Floor rows do not enter the median, so removing the `1746 floor` row does not move it either.
- The corpus cap (`CORPUS_SUITE_CAP_MS=600000`) is not crossed. Every value moves down, so the step-3 drift
  gate cannot refuse (it bounds growth only).

### Property List

- P1: `scripts/suite-durations.tsv` prices `tests/scripts/no-tofu-ssh-mutation` at its current
  `merge_group` median, `src=measured`, at or below 180000 ms.
- P2: No file outside `knowledge-base/` references the retired probe. The one exception is the
  preflight-discoverability ledger comment (CTO Q5), and no probe row is left in either manifest.
- P3: The sweeper stops acting on #13881: no `needs-attention` re-label, and no `SCRIPT_REFUSAL` for a
  missing script.
- P4: Every durations-table consumer stays green on the final tables.

### Cut List

- The full `--runs 5 --write` regen that the probe suggests → P1 → the one-row recipe already covers it,
  and the full regen is blocked by #14478 (CTO Q1).
- Repacking legs → no property in the list → deferred to #14478 (CTO Q4).
- Editing the preflight-discoverability ledger comment → no property → left (CTO Q5).
- A new guard or test → no property. The existing consumers enforce P4, and P2 is a one-shot census AC.

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-12-21-a-test-pin-copied-from-a-priced-table-and-the-three-oracles-it-took-to-replace-it.md`:
  run every consumer. A summed pin that breaks is replaced with a derived oracle, never a new literal. Its
  session errors apply too: push in its own Bash call before any `gh pr` call; never carry a path variable
  across Bash calls (`rm -rf` hook); the affected gate refuses (rc 4) on a `scripts/test-all.sh` edit while
  full-gate siblings run, so record that refusal instead of retrying.
- Runbook `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` § "Re-price one row
  from merge_group medians", steps 1-5. Step 5 lists the consumer set and the commit-message evidence contract.

## Implementation Phases

### Phase 1 — Retire the probe (commit A)

1. `git rm scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`.
2. In `scripts/test-all.sh`, delete the two lines (the comment and the `run_suite`). Read the file first.
3. Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`. It must print
   `vs incumbent: 0 moved, 0 new, 1 no longer registered` and
   `durations delta: +0 floor row(s), -1 stale row(s)`, plus a stderr line
   `WARN: dropping unregistered incumbent row 'scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881'`.
   It removes exactly one row from each table and changes no header line (replayed in a sandbox at plan
   review). Paste its stdout into commit A's message.
4. `git grep -n no-tofu-ssh-mutation-runtime -- ':!knowledge-base'` must print only the
   preflight-discoverability ledger comment lines.

### Phase 2 — Re-price the row (commit B), runbook steps 1-5

1. **Step 1 (scratch).** List green `merge_group` runs of `ci.yml` and download `suite-timings-scripts-*` for
   the newest 5 runs that have artifacts. Run the generator over them into `$WORK/fresh.tsv`, then read the
   `tests/scripts/no-tofu-ssh-mutation` row and the per-run values with the runbook's loop. Continue only if
   the fresh row is `measured` and at least 3 runs are non-zero. Use the generator's median, never the
   plan-time 39252 (CTO Q2).
2. **Step 2.** Hand-edit only the ms field of `tests/scripts/no-tofu-ssh-mutation	337702	measured` in
   `scripts/suite-durations.tsv`. The runbook's `diff <(awk … fresh.tsv) <(awk … scripts/suite-durations.tsv)`
   must print nothing.
3. **Step 3 (scratch gate against the merge-base).** Expect exit 0 and `0 moved`. Any violation is a stop,
   not `--allow-growth`: this PR only decreases weights, so a violation means the edit is wrong.
4. **Step 4.** Run `python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --write`.
   It must print `already in parity — untouched` for the durations table and `0 moved`. The manifest diff
   is empty: the header already reads `generated-from-run=incremental`, and `default-weight-ms` stays 1740
   (sandbox replay at plan review).
5. **Step 5.** Run the 15 remaining durations consumers listed in Research Insights and the legs-table
   readers (Research Insights › Consumers of the legs table), plus `bash scripts/lint-orphan-test-suites.sh` (the registration removal must leave no
   orphan). If a consumer goes red on a pinned sum, replace the pin with a derived oracle from the tables
   (learning above), not a new literal.
6. Commit B's message carries the run ids, the per-run ms values, the median, and the step-3 and step-4
   stdout lines (`0 moved`, `already in parity — untouched`).

Use two commits, as #14474 did (`15491addc9`). Commit B's message is the only record of the drift-gate
result, because CI does not re-run the gate.

### Phase 3 — Issue hygiene (before `gh pr ready`)

1. `gh issue edit 13881 --remove-label follow-through --remove-label needs-attention`. Run this **before**
   `gh pr ready`. The sweeper refuses (`SCRIPT_REFUSAL`, `scripts/sweep-followthroughs.sh` "missing in repo
   HEAD" arm) on any labeled issue whose script is gone, and its closed-issue query also keys on
   `follow-through` (CTO Q3).
2. The PR body carries `Closes #13881` (in the body, not the title), the probe's ACTION REQUIRED line, and
   the commit-B evidence block.
3. Post one line on #14478 noting that leg 7 lost ~298 s of committed weight and was not repacked (CTO Q4).

## Files to Edit

- `scripts/test-all.sh`: remove the probe's comment line and its `run_suite` line.
- `scripts/suite-durations.tsv`: re-price the target row's ms field. The regen removes the probe's floor row.
- `scripts/suite-shard-legs.tsv`: the regen removes the probe's leg row. Header lines change only if the
  generator rewrites them.

## Files to Delete

- `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`
- `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`

## Files to Create

None (beyond this plan, `tasks.md`, and `decision-challenges.md` under the spec dir).

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries under `plugins/soleur/test/` run
in no gate; it names `scripts/test-all.sh`). **Acknowledge.** It is a different concern: registering
unregistered batteries, not this probe. This PR removes one registration line, and #7942 stays open.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The worst case is a CI `test-scripts`
  leg that is mis-weighted or red on a consumer suite, which blocks the merge queue for maintainers until
  the row is fixed.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure vector. The diff edits
  CI timing tables and deletes a read-only probe. The probe's `GH_TOKEN` read path goes away with it.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** CI manifest data plus a deleted soak probe touch no user data or
  runtime surface, so `aggregate pattern` does not apply.

## Observability

The change adds no runtime surface. The committed-weight guards and the follow-through sweeper are the
signals.

```yaml
liveness_signal:
  what: "scripts/test-all-corpus-weight-budget.test.sh and plugins/soleur/test/scripts-shard-manifest.test.sh run in the CI test-scripts shards over the committed tables; the sweeper no longer processes #13881 once its follow-through label is gone"
  cadence: "per PR / per merge_group run; sweeper daily"
  alert_target: "red required `test` check on the PR or merge queue; failed scheduled-followthrough-sweeper.yml run"
  configured_in: "scripts/test-all.sh registrations; .github/workflows/scheduled-followthrough-sweeper.yml"
error_reporting:
  destination: "GitHub Actions check runs (ci.yml test-scripts legs, scheduled-followthrough-sweeper.yml)"
  fail_loud: "the manifest parity suite names the phantom or missing label; the sweeper prints 'script ... missing in repo HEAD' and reds the run"
failure_modes:
  - mode: "the re-priced suite regresses above its new weight after merge"
    detection: "scripts/watch-shard-balance-11564.sh drift rows; the next ADR-242 re-price"
    alert_route: "shard-balance-watch issue / red `test` check"
  - mode: "#13881 keeps the follow-through label after the probe is deleted"
    detection: "scripts/sweep-followthroughs.sh SCRIPT_REFUSAL; prevented by Phase 3 step 1 before gh pr ready"
    alert_route: "scheduled-followthrough-sweeper.yml workflow failure"
logs:
  where: "GitHub Actions run logs and suite-timings-* artifacts"
  retention: "14 days (artifacts), 90 days (logs)"
discoverability_test:
  command: grep -oP '^tests/scripts/no-tofu-ssh-mutation\t([0-9]{1,5}|1[0-7][0-9]{4}|180000)\tmeasured$' scripts/suite-durations.tsv
  expected_output: "measured"
```

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This infrastructure/tooling change is confined to CI test manifests
and one follow-through probe.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Re-price it via ADR-242" | Phase 2 (one-row recipe, CTO Q1/Q2) | mapped |
| 2 | "retire the probe per its own printed instructions (delete scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.{sh,test.sh}, its run_suite line in scripts/test-all.sh and its manifest rows in scripts/suite-durations.tsv / scripts/suite-shard-legs.tsv" | Phase 1; Files to Delete; Files to Edit | mapped |
| 3 | "run the probe locally with GH_TOKEN to read its exact text" | Research Insights › Premise Validation (verbatim output) | mapped |
| 4 | "remove the needs-attention and follow-through labels, close the issue" | Phase 3 steps 1-2 (`Closes #13881`) | mapped |
| 5 | "grep every consumer of suite-durations across *.test.sh including scripts/followthroughs/" | Research Insights consumer list; Phase 2 step 5 | mapped |
| 6 | "do NOT touch #14348 … do NOT implement #14252" | Premise Validation constraint check; AC8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Probe deletion + test-all.sh edit + manifest rows | "retire the probe per its own printed instructions" | asked |
| `suite-durations.tsv` row re-price | "Re-price it via ADR-242" | asked |
| Label removal / `Closes #13881` | "remove the needs-attention and follow-through labels, close the issue" | asked |
| #14478 one-line comment | inferred: the CTO Q4 ruling defers the repack to #14478; one comment keeps that tracker accurate | inferred |

### Split Assessment

- Subsystems touched: 1 (`scripts`)
- Planned files: 5 (3 edits, 2 deletes) | Estimated changed lines: ~955 (950 lines deleted with the two
  probe files, per `wc -l`, plus about 5 manifest/runner lines)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The line count crosses 800 only because of two pure deletions; the hand-edited
  diff is about 5 lines.

## Acceptance Criteria

(`MB="$(git merge-base HEAD origin/main)"` in every AC command.)

- [ ] AC1: `git grep -n no-tofu-ssh-mutation-runtime -- ':!knowledge-base'` prints only lines of
  `plugins/soleur/test/preflight-discoverability-test.test.ts` (the CTO-Q5 ledger comment), and
  `grep -n '# #13881:' scripts/test-all.sh` prints nothing.
- [ ] AC2: `awk -F'\t' '$1 == "tests/scripts/no-tofu-ssh-mutation"' scripts/suite-durations.tsv` prints
  `tests/scripts/no-tofu-ssh-mutation\t<ms>\tmeasured` with `ms <= 180000`. That ms equals the work-time
  generator row (the step-2 `diff` printed nothing). Commit B's message records the run ids, the per-run
  values (at least 3 non-zero), and the step-3/step-4 stdout lines (`0 moved`, `already in parity — untouched`).
- [ ] AC3 (scope): `git diff "$MB" -- scripts/suite-durations.tsv | grep -E '^[-+][^-+#]' | cut -f1 | sed 's/^[-+]//' | sort -u`
  prints exactly `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` and `tests/scripts/no-tofu-ssh-mutation`.
  `git diff "$MB" -- scripts/suite-shard-legs.tsv | grep -E '^[-+][^-+#]'` prints only the
  `-scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881	6` line.
  `! git diff "$MB" -- scripts/suite-durations.tsv | grep -q growth-acked` exits 0.
- [ ] AC4: Each of the 15 remaining durations consumers and each legs-table reader in Research Insights exits 0 on the final tree, as does
  `bash scripts/lint-orphan-test-suites.sh`. CI's required `test` check is green on the pushed head.
- [ ] AC5: `gh issue view 13881 --json labels --jq '[.labels[].name] | (index("follow-through"), index("needs-attention"))'`
  prints `null` twice before `gh pr ready` runs.
- [ ] AC6: The PR body carries `Closes #13881` (not in the title), the probe's verbatim ACTION REQUIRED
  line, and the commit-B evidence block.
- [ ] AC7: The Observability `discoverability_test` command prints `tests/scripts/no-tofu-ssh-mutation\t<ms>\tmeasured`
  on the final tree. Before the edit it prints nothing and exits 1, which was verified at plan time. This is
  the probe's own pricing predicate (`src == measured`, `ms <= 180000`) without the network half.
- [ ] AC8: `git diff --name-only "$MB" -- ':!knowledge-base'` lists only the files in Files to Edit and Files
  to Delete. No file under `apps/web-platform/infra/` and no tunnel-connector or `SOLEUR_TEST_JOBS` site
  (#14348 / #14252) appears.

## Test Scenarios

- `unit`: Given the re-priced row and the removed probe registration, when
  `plugins/soleur/test/scripts-shard-manifest.test.sh` runs, then keys parity holds, with no phantom
  durations row or leg row.
- `unit`: Given the re-priced row, when `scripts/test-all-corpus-weight-budget.test.sh` and
  `scripts/test-all-fast-tier-budget.test.sh` run, then both pass (the value decreased, so no cap is crossed).
- `unit`: Given the final tables, when `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` runs,
  then its derived oracle (from #14474) passes unchanged.
- `unit`: Given the deleted `.test.sh` and its removed `run_suite` line, when `scripts/lint-orphan-test-suites.sh`
  runs, then it reports no orphan.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- **Window drift.** Never copy 39252 (plan time) or 44272 (the brief) into the table. Take the generator's
  work-time row from runbook step 1.
- **Do not use the probe's first hint** (`--runs 5 --write`). The G1 drift gate refuses a full regen while
  #14478 is open (CTO Q1).
- **Push before `gh pr`.** After any commit, push in its own Bash call before any `gh pr` / `gh issue`
  call, because the pre-push hook blocks combined calls (learning session error 3).
- **`$WORK` does not survive Bash calls.** Re-set it from the printed path, and never `rm -rf` an unset
  variable (learning session error 4).
- **Affected-gate refusal.** An edit to `scripts/test-all.sh` forces the full gate, and the affected gate
  may refuse (rc 4) under sibling contention. Run the named consumers by hand and let CI be the full gate.
  Record the refusal in the PR body.
- **Post-review `origin/main` merge conflict on the TSVs.** Keep this branch's reviewed row and run
  `--incremental --write`. Do not re-sample a window.

## References

- #13881 (this issue), PR #14184 (the runtime fix), precedent PR #14474 / #14159, blocked full re-price
  #14478, residuals #14480, epic #11556.
- ADR-242 (one-row re-price amendment), ADR-313 (arm-split, not used: the timing passed).
- CTO rulings Q1-Q5: `knowledge-base/project/specs/feat-one-shot-13881-reprice-no-tofu-ssh-mutation/decision-challenges.md`.
