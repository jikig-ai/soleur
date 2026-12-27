---
title: "fix(infra): make web-host-provisioner-parity-mutation cheap enough to stay inside its 720 s bound"
type: fix
date: 2026-12-24
slug: fix-provisioner-parity-mutation-suite-bound
branch: feat-one-shot-14278-parity-suite-timeout
issue: 14278
closes: 14278
lane: single-domain
brand_survival_threshold: none
---

# fix(infra): make web-host-provisioner-parity-mutation cheap enough to stay inside its 720 s bound

## Enhancement Summary

**Deepened on:** 2026-12-24, with three agents: CTO (ruling), code simplicity, architecture (correctness).

- The CTO ruled for the two edits only, left Guard 2's scanners, the bound and the weight row alone, and set AC4.
- AC2 now covers both files and uses the merge base, so it proves that no anchor, `[FAIL]` text or floor changed.
- Phase 2 records the one behaviour difference of `cp -R` and fixes a comment that would go stale.
- The correctness seat fuzzed old against new `written_by` (120,000 calls, no difference) and reproduced every Guard Contract row.

## Overview

`apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` is killed at its 720 s bound (rc=124, no
failed assertion) in Infra Validation `deploy-script-tests (1/4)`. That red check blocks the jump-holder flip
(PR #14397, standby PR #14398), whose preflight counts any red check.

The suite runs 143 cases one after another. Each case restores the sandbox twice, applies one mutator and runs the
real guard once. Two parts of that cost are avoidable, and removing them changes no verdict:

1. **Guard, `written_by()`** compiles and runs regexes on every line of three files for every destination. Every
   arm needs the destination (or its `$VAR` / `${VAR}`) to be literally on the line, so one substring test can skip
   the other lines.
2. **Battery, `restore()`** starts one `cp` process per file, about 144 files, twice per case. One recursive `cp`
   does the same copy.

No row, anchor, floor, file name, registry row or bound changes.

## Research Insights

### Evidence

| Measurement | Value | Source |
|---|---|---|
| Timed-out CI runs | reached rows X8-X12 at 720 s, so a full pass needed about 800 s (estimate) | job logs 159317790562, 159088589630, 158737164921 |
| Normal CI pass | 423-580 s; one passing run took 657 s | comments on #14278; `suite-timings-infra-0` of run 51453577495 |
| Guard, one run, dev host | 1984 ms before, 994 ms after | 5-run mean |
| Guard main program | about 1.9 s before, 0.18 s after | `time python3` on the extracted program |
| Battery, dev host, load about 13 on 16 cores | 18 rows in 60 s before (about 476 s for 143, extrapolated); 254 s for all 143 after | one full prototype run in a scratch checkout |
| Battery verdict after | `143 passed, 0 failed (143 cases)`, rc 0 | same run |
| `written_by` old vs new | 209 calls, 20 true, 0 mismatches | differential over the real inputs |

The speed-up is about 1.9x. Applied to the estimated 800 s worst case it gives about 420 s against 720 s, and
about 225-346 s for a normal pass. These are projections: the gain was measured on a 16-core dev host against an
extrapolated baseline, and its transfer to a 4-vCPU runner is unverified until AC4.

### Property List

- P1. The suite finishes well inside 720 s on a slow runner.
- P2. Every row still runs, with the same anchor, and every floor still holds.
- P3. No bound is raised and no `_SUITE_BOUNDS` entry is added (operator policy P1, 2026-12-17).

### Cut List

- Split into two or more suite files -> P1 -> covered by the cheaper rows. Not needed.
- Parallel rows in per-worker sandboxes -> P1 -> covered by the cheaper rows; it would also compete with the
  other suites of a `-P 4` leg on 4 vCPUs.
- Raise the bound -> barred by P3.
- A bulk skip in Guard 2's scanners -> P1 -> saves only 3-14% of a row, in a function documented as fail-open
  (CTO ruling).

### Premise Validation

#14278 is open. #13055 (cleanup trap resumes after SIGTERM) is open and stays separate. #14397 and #14398 are open
and touch neither file this plan edits (`tunnel.tf`, `web-hosts-generic.test.sh`, `jump-holder*` and docs), so
there is no merge conflict. `collision-precheck.sh 14278` listed #14562 and #14613, which edit neither
file, and #14631, which is this branch's own PR.

### Governing rule and precedent

`plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md`, section "Slow or timing-out tests",
lists exact-output speedups first and splitting last. The H4 paragraph in
`apps/web-platform/infra/run-registered-suites.sh` says the same. #13796 (PR #14338) is the worked example.

### Registries and pins checked by grep

No file is created, renamed or split, so none of these change. They are listed because a split would have had to
update each one:

- `apps/web-platform/infra/suite-durations.tsv` (319000 `measured`) and `suite-shard-legs.tsv` (leg 1)
- `apps/web-platform/infra/suite-bounds-baseline.tsv` (720) and `_SUITE_BOUNDS` in `run-registered-suites.sh`,
  compared by `suite-bounds-ratchet.test.sh`
- `.claude/hooks/grep-q-pipe-guard.test.sh` (`FILES_8855`, `PIN_8855=7`)
- `apps/web-platform/infra/lib/mutation-scorer-consumers.test.sh` (derives its list of scorer consumers)

The battery's own source pins (one `open(`, one `os.path.join(INFRA`, the literal `read("...")` sites and the
Guard 2 spelling counts) are unaffected: the new guard line contains none of those tokens.

## Implementation Phases

### Phase 1 - Guard: skip lines that cannot match

In `apps/web-platform/infra/web-host-provisioner-parity.test.sh`, `written_by()`, add this as the first statement
of `for line in text.split('\n'):`, with a short comment giving the reason:

```python
if not any(t in line for t in tokens): continue
```

Why this is exact: `tokens` is `[dest]` plus `$VAR` and `${VAR}` when mapped. The `- path:` arm needs
`dest`, and every other arm needs `re.escape(tok)` inside a segment, or `_last_path(seg)` equal to a token.
Segments are substrings of the line, and no pattern ignores case. A wrong filter can only make the function return
False more often, which reports a destination as uncovered (RED). It cannot turn a finding green.

### Phase 2 - Battery: restore with one copy

In `web-host-provisioner-parity-mutation.test.sh`, replace the per-file loop in `restore()` with:

```bash
cp -R "$PRISTINE_REPO/." "$TF_REPO/" || {
  # the existing FATAL text and `exit 2`, without the per-file name (cp names the file itself)
}
```

`PRISTINE_REPO` holds only the sandbox files. X24 also puts its target there, and removes it before the next
restore. Add a comment saying that nothing extra may be in `PRISTINE_REPO` when `restore()` runs, because it would
now be copied into the sandbox. Unlike the loop, `cp -R` returns 0 if a file is missing from
`PRISTINE_REPO`; nothing in the battery removes one, and an unreadable file or a missing directory still fails. As today, restore overwrites files and does not delete extras; rows that create extras remove them.
Keep the comment above `restore()` that explains why it fails loudly. Update the comment above `TF_FILES` that says
"copy and restore loops".

### Phase 3 - Verify

Run the guard, then the battery once, then the tests in AC3. Check by hand once that a failing copy (an unreadable
file in `PRISTINE_REPO`) prints the FATAL text and exits 2. Push and read leg 1/4.

## Files to Edit

- `apps/web-platform/infra/web-host-provisioner-parity.test.sh`
- `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`

## Files to Create

None.

## Guard Contract

### Guard 1 — written_by line filter

**Property.** `written_by(text, dest, var_map)` returns the same value with the line filter as without it, for every text, destination and variable map.

**Assembly.** All callers go through the one function: the coverage loop (cloud-init, bootstrap with `bs_vars`, envwriter) and `heredoc_scoped_vars`. The filter reads the same `tokens` list as the arms, so an arm added later over `tok` is covered automatically. An arm that matches something other than a token would not be; the code comment says so.

**Mutation matrix.**

| # | Mutation | Expected | Checked in scratch |
|---|---|---|---|
| 1 | Filter on `dest` only, ignoring `$VAR` / `${VAR}` | guard RED on the unmodified tree, so the battery's baseline row fails | yes, 2 findings |
| 2 | `all(...)` instead of `any(...)` | RED on the unmodified tree | yes, 2 findings |
| 3 | Filter inverted (`not` dropped) | RED on the unmodified tree | yes, 13 findings |
| 4 | `return False` instead of `continue` (stops at the first non-matching line) | RED on the unmodified tree | yes, 13 findings |

**Harness rows.** Making `restore()` a no-op after the first copy fails the battery from row M2b (checked in scratch). The must-PASS input that differs from the shipped tree is control-B (a new destination with a real fresh-boot writer), which stays GREEN.

**Anchor.** The floors in the battery (98 mutations, 7/6 and 24/23 probes) and `FLOOR_DESTS = 96` in the guard are not edited; AC2 checks that in the diff.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The guard could report a false red in Infra Validation and hold up infrastructure merges.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure path. Both files are CI test code that reads repository files.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** test-only change; a wrong filter fails closed.
- threshold: none, reason: both edited files are CI test scripts under `infra/`; neither is delivered to a host or read by Terraform.

## Observability

```yaml
liveness_signal:
  what: "one PASS or RED line per suite, plus a per-suite duration row in the suite-timings-infra-0 artifact"
  cadence: "every Infra Validation run"
  alert_target: "the deploy-script-tests (1/4) check on the PR or on main"
  configured_in: "apps/web-platform/infra/run-registered-suites.sh"
error_reporting:
  destination: "GitHub Actions error annotation"
  fail_loud: "suite exceeded its 720s bound"
failure_modes:
  - mode: "the suite slows down again and reaches the bound"
    detection: "rc=124 and the elapsed time in the RED line; durations in the timings artifact"
    alert_route: "red leg 1/4"
  - mode: "sandbox restore fails"
    detection: "FATAL: could not restore the file(s) cp names above, exit 2"
    alert_route: "red leg 1/4"
logs:
  where: "Actions job log and leg artifact"
  retention: "GitHub Actions default for the repository"
discoverability_test:
  command: "bash apps/web-platform/infra/run-registered-suites.sh --list"
  expected_output: "web-host-provisioner-parity-mutation.test.sh"
```

## Open Code-Review Overlap

None. No open `code-review` issue names either file.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Stop apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh from exceeding its 720s per-suite bound" | Phases 1-2, AC4 | mapped |
| 2 | "Keep every mutation row, its anchor attribution and the anti-vacuity floors" | AC1, AC2 | mapped |
| 3 | "Prefer the smallest change that gives a durable margin" | two edits in two files | mapped |
| 4 | "Keep the SIGTERM trap-cleanup defect (#13055) out of scope" | not touched | mapped |
| 5 | "The plan must name every registry, pin, durations row and test a new or renamed file has to update, found by grep" | "Registries and pins checked by grep" | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Guard line filter | "a cheaper guard run" | asked |
| Single-copy restore | "run rows faster" | asked |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 2 | Estimated changed lines: about 20
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1. The battery exits 0 and its last line is `=== provisioner-parity mutation: 143 passed, 0 failed (143 cases) ===`. If main adds rows first, the count is main's count.
- [x] AC2. In `git diff origin/main...HEAD`, every changed line of the battery is inside `restore()` or in a comment about restoring. The guard has zero deleted lines, and its only added lines are the filter and its comment inside `written_by()`. This is what proves that every row, anchor, `[FAIL]` text and floor is unchanged.
- [x] AC3. These pass: `apps/web-platform/infra/web-host-provisioner-parity.test.sh`, `apps/web-platform/infra/lib/mutation-scorer-consumers.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh` and `scripts/guard-vacuity-floor.test.sh`.
- [x] AC4. On the PR's first completed `deploy-script-tests (1/4)` run, the suite's row in the `suite-timings-infra-0` artifact (the suffix is the zero-based job index) is PASS with at most 360000 ms. No rerun to get a better number. If it is PASS but above 360000 ms, still merge, use `Ref #14278` instead of `Closes #14278`, and do the split next.
- [x] AC5. `git diff --name-only origin/main...HEAD` lists only the two files in "Files to Edit" and planning artifacts under `knowledge-base/`.

> **Amended 2026-12-24 (review of #14631):** AC1 and AC2 describe the first version. The review added one green
> row, `control-E`, so the battery now ends at 144 cases. It is the only departure from AC2 as written: no existing row, anchor, `[FAIL]` text or floor is changed or removed.
> `restore()` copies the explicit file list with one `cp --parents`, not the whole tree with `cp -R`.
>
> **AC4 result:** run 51557484823, attempt 1, head f37e886dcb (before the review fixes): PASS, 269000 ms.
>
> AC5 held until the compound step, which added one bullet to `plugins/soleur/skills/work/references/work-scratch-sandboxes.md`.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-12-24: the two edits only, with no split and no parallel rows. The bound (720) and the weight row (319000) stay as they are in this PR; the manifest generator re-weights from measured runs. The CTO's own 60,000-case differential of `written_by` had 0 mismatches. Dissent: the dev-host gain may not carry over to the runner, and future row growth can use up the margin; if it does, split the suite.

## Risks

- **CI gain differs from the dev-host gain.** AC4 measures it on CI. If AC4 is missed, the next step is the split, not a bound change.
- **A later arm in `written_by` that does not use `tok`** would be filtered out. It would fail RED, and the code comment warns about it.
