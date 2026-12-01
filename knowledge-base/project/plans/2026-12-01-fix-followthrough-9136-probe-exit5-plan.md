---
title: "fix(followthroughs): make the #9172 archive-kb probe notify-only (exit 5, not 0)"
type: fix
date: 2026-12-01
slug: fix-followthrough-9136-probe-exit5
branch: feat-one-shot-9172-probe-exit5
issue: 9172
closes: none
lane: procedural
---

# fix(followthroughs): make the #9172 archive-kb probe notify-only (exit 5, not 0)

## Overview

The follow-through probe for tracker #9172 (`scripts/followthroughs/archive-kb-staged-rename-9136.sh`)
exits 0 when either re-evaluation trigger fires. The sweeper reads 0 as PASS and closes the tracker,
but a fired trigger here means the archive-kb.sh fix is due, not done: #9172's two acceptance criteria
are still unticked. This change moves both trigger arms to exit 5 (ACTION REQUIRED, notify-only), so the
tracker stays open and is commented on each sweep instead of being closed.

The PR is `Ref #9172`, never `Closes`: the tracker closes when the archive-kb.sh fix lands (or #7400
makes it moot), by a human.

**Out of scope (explicit):** the #9172 issue body's `soleur:followthrough` directive. It currently
lacks the `scripts/followthroughs/` prefix, so the sweeper refuses it (comment on #9172,
2026-12-01). Fixing it makes this probe reachable for the first time; that edit comes after this PR
merges and needs the owner's typed go. This PR must not touch the issue.

## Research Insights

**Premise Validation.** #9172 is OPEN, both ACs unticked. #7400 is OPEN. The probe is on main
(mode 100755) and runs to exit 2 locally today (neither arm fired). The brief's "update the matching
test row" premise is **stale**: `git grep -n archive-kb-staged-rename` outside
`knowledge-base/project/specs/archive/` finds only the probe itself. There is no
`archive-kb-staged-rename-9136.test.sh`, no `scripts/test-all.sh` registration, and no row in
`scripts/suite-shard-legs.tsv` / `scripts/suite-durations.tsv`. The repo-wide probe scans
(`scripts/sweep-followthroughs.test.sh` S2D-10, `scripts/followthrough-exec-bit.test.sh`) check shebang
and exec bit only. So the test is created, not updated (CTO ruling below). Collision pre-check
(`collision-precheck.sh 9172`): one hit, PR #13308, which is this branch's own draft PR; no foreign run.

**Sweeper action per exit code** (`scripts/sweep-followthroughs.sh`, open-tracker path, the `verdict=`
case near `5) verdict="ACTION REQUIRED"`; closed-tracker path, the `# ACTION REQUIRED on a CLOSED
issue` arm):

| Exit | Open tracker | Closed tracker |
|---|---|---|
| 0 | PASS: **closes** the tracker | no action, no comment |
| 2 | NOT YET comment, stays open | no action |
| 5 | ACTION REQUIRED comment every sweep, stays open | comment, no reopen |

The other codes (1 FAIL/reopen, 3 CANNOT ESTABLISH, 78/other TRANSIENT) are in the convention runbook
cited next; this probe never emits 1 or 3.

**Credential reach (checked).** The sweeper runs each probe under `env -i` with a pinned `PATH`/`HOME`
plus only the names in the directive's `secrets=` clause. The #9172 directive already declares
`secrets=GH_TOKEN`, so arm 1's `gh issue view 7400` is authenticated once the directive's path prefix is
fixed; the later directive edit must keep `secrets=GH_TOKEN`.

**Convention.** `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`
§Author workflow, "A registered sub-vocabulary inside the TRANSIENT bucket, for NOTIFY-ONLY probes":
2 = NOT YET, 3 = CANNOT ESTABLISH, 5 = ACTION REQUIRED; "A notify-only probe should say so in its
header and assert the never-0/never-1 invariant in its own suite — an exit-code contract nothing drives
is a comment." The operator ends such a tracker by closing it AND removing the `follow-through` label.

**Precedents.** `scripts/followthroughs/legacy-cf-final-charge-13198.{sh,test.sh}` (122-line suite,
exits 5 / 78, never 0 or 1) and `tty-ack-migration-9387.{sh,test.sh}`. Registration footprint of a
probe suite: one `run_suite "<label>" bash scripts/followthroughs/<name>.test.sh` line (both label forms
`scripts/<name>` and `scripts/followthroughs/<name>` exist; the tsv key is the label) with a
comment in `scripts/test-all.sh` (the explicit-registration block near the `legacy-cf-final-charge-13198`
line, because `scripts/followthroughs/*.test.sh` is not in `SUITE_GLOBS`), plus one row each in
`scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`, produced by
`python3 scripts/regenerate-shard-manifest.py --incremental --write` (flags verified with `--help`).

**Learnings.** Sharp edge "A plan that makes a follow-through probe's verdict newly REACHABLE must read
what each exit code TRIGGERS" (#11393, learning
`2026-10-28-a-probe-that-could-finally-pass-would-have-closed-its-tracker-on-pre-restart-evidence.md`):
the directive fix that follows this PR makes this probe reachable; with today's `exit 0` arms, the
first twin or #7400's close would auto-close #9172 with its ACs unmet. That is why this PR lands first.

**Property List.**
1. When either trigger fires, #9172 stays open and the sweeper posts a human-visible ACTION REQUIRED.
2. When neither fires, the sweeper reports NOT YET (exit 2), unchanged.
3. The probe can never exit 0 or 1, and a regression that restores 0 turns CI red.

**Cut List.** None. The ask names three mechanisms (two literal flips, a header rewrite, a test); each
buys a listed property and no existing mechanism covers property 3 (no suite drives this probe).

## Files to Edit

- `scripts/followthroughs/archive-kb-staged-rename-9136.sh`
  - Arm 1 (dependency, `#7400` closed): `exit 0` → `exit 5`.
  - Arm 2 (event-grep, twin count > 0): `exit 0` → `exit 5`.
  - Header lines "Re-eval trigger" (≈12-16): reword so firing means "the fix is due; a human acts",
    not closure.
  - Header "Exit semantics" block (≈18-21): replace with `5 = ACTION REQUIRED` (either arm fired;
    notify-only, a human closes #9172, including when #7400 makes the fix moot), `2 = NOT YET`
    (neither arm fired, or the specs tree is not laid out), `78 = refused under xtrace`, and an explicit
    "never exits 0 or 1" line naming why (0 closes the tracker, 1 reads as FAIL). Drop the
    `1 = FAIL (unused here)` line. Add a one-line NOTIFY-ONLY note and a one-line retirement pointer:
    "retire per followthrough-convention.md §Author workflow (close #9172 AND remove its label), and
    delete everything `git grep -l archive-kb-staged-rename-9136` lists outside knowledge-base/".
  - Echo lines and all other logic: unchanged.
- `scripts/test-all.sh`: one `run_suite "scripts/followthroughs/archive-kb-staged-rename-9136" bash scripts/followthroughs/archive-kb-staged-rename-9136.test.sh`
  line with a one-line comment, in the explicit followthrough-suite block (near
  `tty-ack-migration-9387`, which uses the same `scripts/followthroughs/<name>` label form). The
  label is fixed as written; the tsv rows key on it.
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`: one row each, generated by the
  regenerate script, never hand-typed.

## Files to Create

- `scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` (mode 100755, ~60-100 lines, modelled
  on `legacy-cf-final-charge-13198.test.sh`). Copies the probe into `<tmp>/scripts/followthroughs/`
  (the probe derives `REPO_ROOT` from `BASH_SOURCE`, two levels up) with a synthetic
  `<tmp>/knowledge-base/project/specs{,/archive}`, and runs it the way the sweeper does:
  `env -i PATH="<stubdir>:/usr/bin:/bin" HOME=<tmp>/home bash <copy>` (or via its shebang), with a stub
  `gh` whose output and exit come from a file in the fixture. Before any case it FATALs unless
  `PATH=<stubdir>:/usr/bin:/bin command -v gh` resolves to the stub. Reporter self-test plus a
  minimum-assertion floor before the verdict. Uses `mktemp -d` + `trap` cleanup; no network; no git;
  no real `gh`.

## Implementation Steps

1. **RED.** Write the suite first. Run it against the unchanged probe; T1 and T2 must fail (they see
   0), the others pass. Record the RED output. This run is mutation rows M1+M2 of the Guard Contract.
2. **GREEN.** Flip the two literals; rewrite the header. Re-run the suite: all cases pass. Then apply
   M4, M5 and M6 to a scratch copy by hand (`sed` on a copy, never the tracked file) and confirm the suite
   reds on each; record the output.
3. Register in `scripts/test-all.sh`; run
   `python3 scripts/regenerate-shard-manifest.py --incremental --write`; confirm the diff touches only
   the new suite's rows.
4. Run `bash scripts/followthrough-exec-bit.test.sh` and the sweeper suite's S2D-10 shape check
   (exec bit and shebang on the new file), plus `shellcheck` on both files.
5. Do not edit #9172 or any workflow. No dispatch.

## Test Scenarios

Each case asserts the exact exit code, so together they prove "never 0, never 1" for every `exit`
statement in the probe (arm 1, arm 2, missing-tree guard, fall-through, xtrace refusal).

| # | Setup | Expected exit |
|---|---|---|
| T1 | stub `gh` prints `CLOSED`; **no** specs tree at all (also proves arm 1 runs before the tree guard) | 5 |
| T2 | `gh` prints `OPEN`; `specs/feat-x` + `specs/archive/20261101-120000-feat-x` | 5 |
| T4 | `gh` prints `OPEN`; `specs/feat-a` + `specs/archive/20261101-120000-feat-b` (no twin) | 2 |
| T5 | `gh` exits non-zero with no output; tree as T4 | 2 |
| T6 | `gh` prints `OPEN`; `specs/` present, no `specs/archive/` | 2 |
| T7 | probe run under `bash -x` | 78 |

T5 matters: a `gh` outage must not read as CLOSED (the `grep -qi '^CLOSED$'` anchor keeps it NOT YET).
Cut at review (logic this PR does not change): the legacy dashed-stamp twin and the `^feat` filter.

## Guard Contract

### Guard 1 — archive-kb-staged-rename-9136 exit-code suite

**Property.** The #9172 probe never exits 0 or 1, and exits 5 exactly when #7400 is closed or a
live∩archive spec twin exists (either stamp lineage), else 2 (or 78 under xtrace).

**Assembly.** Every `exit` statement in `scripts/followthroughs/archive-kb-staged-rename-9136.sh`
(xtrace refusal, arm 1, the missing-tree guard, arm 2, the final fall-through) and both inputs the
arms read: the `gh issue view 7400` output and the `knowledge-base/project/specs{,/archive}` listing
after the two-prefix `sed` strip. The suite reaches them through one chokepoint: running the copied
probe under a controlled `PATH` and a synthetic repo root.

**Mutation matrix.**

| # | Mutation | Expected suite result |
|---|---|---|
| M1 | arm 1 back to `exit 0` | RED (T1) |
| M2 | arm 2 back to `exit 0` | RED (T2) |
| M4 | final fall-through `exit 2` → `exit 1` | RED (T4) |
| M5 | second `exit 0` arm after a compliant first (`[[ "$twins" -eq 0 ]] && exit 0` before the fall-through) | RED (T4) |
| M6 | delete the xtrace refusal | RED (T7) |

M1 and M2 are the RED run of Implementation Step 1; M4-M6 are applied to a scratch copy in Step 2.

**Harness rows.**

| # | Edit to the suite | Expected |
|---|---|---|
| H1 | stub dir dropped from the case `PATH` | FATAL at the `command -v gh` pre-check |
| H2 | a case body skipped (assertion count below the floor) | FATAL at the floor, never exit 0 |
| H3 | must-PASS, non-canonical: T4's live and archive dirs with different feat names | 2, suite green |

## Observability

```yaml
liveness_signal:
  what: scheduled-followthrough-sweeper comment on #9172 (NOT YET / ACTION REQUIRED heading)
  cadence: daily sweep
  alert_target: GitHub issue #9172 comment thread (operator notifications)
  configured_in: .github/workflows/scheduled-followthrough-sweeper.yml
error_reporting:
  destination: the sweeper's comment on #9172 plus the workflow run log
  fail_loud: an "ACTION REQUIRED (exit 5)" heading on #9172
failure_modes:
  - mode: a trigger fires
    detection: probe exits 5; sweeper posts ACTION REQUIRED every sweep
    alert_route: "#9172 comment notification to the owner"
  - mode: a regression restores exit 0 or 1
    detection: the new suite goes red in scripts/test-all.sh on CI
    alert_route: PR check failure
logs:
  where: GitHub Actions run log of scheduled-followthrough-sweeper
  retention: GitHub Actions default log retention
discoverability_test:
  command: grep -cE "^\s*exit 5$" scripts/followthroughs/archive-kb-staged-rename-9136.sh
  expected_output: "2"
```

Note: until the #9172 directive is fixed (separate, owner-gated), the sweeper refuses the directive
and the probe does not run in CI; the suite is the only executor until then.

## Acceptance Criteria

- [ ] AC1: `grep -cE '^\s*exit 5$' scripts/followthroughs/archive-kb-staged-rename-9136.sh` prints `2`
      (the two arms), and
      `grep -vE '^\s*#' scripts/followthroughs/archive-kb-staged-rename-9136.sh | grep -cE '\bexit +(0|1)\b'`
      prints `0` (no exit 0 or 1 anywhere in code, including `&& exit 0` forms).
- [ ] AC2: the header's exit-semantics block names 5, 2 and 78, says the probe never exits 0 or 1, and
      no longer contains `0 = PASS` or `close this tracker`.
- [ ] AC3: `bash scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` exits 0 with every case
      (T1, T2, T4-T7) passing; the recorded RED run against the pre-change probe shows T1 and T2
      failing; the recorded M4/M5/M6 scratch-copy runs each red.
- [ ] AC4: the suite is registered in `scripts/test-all.sh` and has exactly one row in each of
      `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`
      (`grep -c archive-kb-staged-rename-9136` = 1 in each).
- [ ] AC5: the new suite is committed 100755 and `bash scripts/followthrough-exec-bit.test.sh` passes.
- [ ] AC6: no change to issue #9172, to any workflow file, or to
      `scripts/followthroughs/reaper-archive-stranded-spec-9113.sh` (`git diff --name-only origin/main`
      lists only the files above plus this plan and its tasks/decision files).
- [ ] AC7: PR body uses `Ref #9172`, not `Closes`.

## User-Brand Impact

- **If this lands broken, the user experiences:** #9172 (an internal engineering tracker) auto-closes
  with its fix still undone, or keeps reading NOT YET when a trigger fired; no product user sees it.
- **If this leaks, the user's data / workflow / money is exposed via:** nothing; the probe reads a
  public issue state and directory names, and its output is a GitHub comment on our own repo.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal follow-through bookkeeping on a P3 tooling defect;
  no user data, no production surface, and none of the touched paths match the preflight sensitive-path
  regex (checked against `fix-round-seats.sh` `SENSITIVE_PATH_RE`).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change. The one technical fork (no
existing test row) was ruled by the CTO agent; see `knowledge-base/project/specs/feat-one-shot-9172-probe-exit5/decision-challenges.md`.

## Scope Check

| Ask item | Plan item | Provenance |
|---|---|---|
| change the two `exit 0` arms to `exit 5` | Files to Edit, probe arms 1 and 2 | ask |
| update the header's exit-semantics block | Files to Edit, header rewrite | ask |
| update the matching test row | new suite + registration (no row existed) | ask, re-scoped by CTO ruling |
| do not edit the #9172 directive | AC6 | ask |

Split assessment: one PR; the change is a single probe and its suite.

## Open Code-Review Overlap

One open code-review issue names a touched file: #7942 (two `*.mutation.sh` batteries in
`plugins/soleur/test/` run in no gate) mentions `scripts/test-all.sh`. **Acknowledge:** different
concern (unregistered plugin mutation batteries); this PR adds one unrelated `run_suite` line and does
not make #7942 better or worse.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- The probe derives `REPO_ROOT` from `BASH_SOURCE`; a suite that runs the probe in place reads the
  real repo's specs tree and is non-hermetic. Always run a copy under a synthetic root.
- The test suite name in `test-all.sh` must match what `regenerate-shard-manifest.py` emits; regenerate,
  do not hand-type tsv rows.
