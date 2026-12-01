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

## Enhancement Summary

**Deepened on:** 2026-12-01
**Scope of the deepen pass (narrowed, disclosed):** the brief asked for a minimal-detail plan for a
two-literal change, so the full every-agent fan-out was not run. Run instead: halt gates 4.6, 4.7, 4.8,
4.11 (`lint-guard-contract.py` green) and 4.12 (Scope Check rewritten to the canonical schema, then
passed); 4.5/4.55/4.9/4.10/4.13 do not trigger. One focused reviewer
(`soleur:engineering:review:test-design-reviewer`) checked the suite design and ran the harness on a
scratch copy of the probe. The plan-review panel (DHH, Kieran, code-simplicity) had already run.

### Key Improvements

> **Superseded at PR review:** see §Review Amendments; the shipped probe and suite are authoritative. T5 no longer pins a `^CLOSED$` anchor (the state is allowlisted) and M7 is now the allowlist row.
1. T5 now pins the `^CLOSED$` anchor (stub prints `NOT CLOSED`); the old T5 took the same path as T4.
2. Mutation rows run inside the suite on every CI run (sibling precedent), not by hand once; new M7
   (anchor drop) and harness rows for the `cmp` landed-check and a single `CASE_PATH`.
3. Cases assert the stdout/stderr marker as well as the exit code, so bash's own exit 2 on a syntax
   error cannot pass as NOT YET.
4. Sweeper launcher described accurately (`FT_LAUNCHER`, `python3 -I` execve reproducing the old
   `env -i` environment); `secrets=GH_TOKEN` confirmed on the #9172 directive.

### New Considerations Discovered
- The probe ignores `gh`'s exit status; only the printed state matters.
- Today the probe exits 2 locally (neither arm fired), so this PR changes no live verdict.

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

**Credential reach (checked).** The sweeper's probe launcher (`FT_LAUNCHER` in
`scripts/sweep-followthroughs.sh`, a `python3 -I` execve) rebuilds exactly the environment of the old
`env -i PATH=<FHS default> HOME=.. NAME=value.. SOLEUR_FT_EARLIEST=..` form: a pinned `PATH`/`HOME` plus
only the names in the directive's `secrets=` clause. The #9172 directive already declares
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
2. When neither fires, the sweeper reports NOT YET (exit 2), unchanged. *(Amended at review: when #7400's state cannot be read and arm 2 finds no twin, or a listing
   cannot be read, it reports CANNOT ESTABLISH, exit 3.)*
3. The probe can never exit 0 or 1, and a regression that restores 0 turns CI red.

**Cut List.** None. The ask names three mechanisms (two literal flips, a header rewrite, a test); each
buys a listed property and no existing mechanism covers property 3 (no suite drives this probe).

## Files to Edit

> **Superseded at PR review:** see §Review Amendments; the shipped probe and suite are authoritative. The retirement pointer prescribed below would have deleted `test-all.sh` and both manifests; the probe's `RETIREMENT:` line replaces it.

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

- `scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` (mode 100755, ~90-120 lines, modelled
  on `legacy-cf-final-charge-13198.test.sh`). Copies the probe into `<tmp>/scripts/followthroughs/`
  (the probe derives `REPO_ROOT` from `BASH_SOURCE`, two levels up) with a synthetic
  `<tmp>/knowledge-base/project/specs{,/archive}`, and runs it the way the sweeper does:
  `env -i PATH="$CASE_PATH" HOME=<tmp>/home bash <copy>` (or via its shebang), with a stub `gh` whose
  output and exit come from a file in the fixture. ONE `CASE_PATH` variable feeds both the pre-check
  and every case; before any case the suite FATALs unless `PATH="$CASE_PATH" command -v gh` resolves to
  the stub. Each case asserts the exact exit code AND the stdout marker (`dependency arm fired` /
  `event-grep arm fired` for 5; no `arm fired` for 2; `refusing to run under xtrace` on stderr for 78),
  so a bash syntax error's own exit 2 cannot pass as NOT YET. An in-suite `mutate` helper (copy the
  probe, apply one `sed`, `cmp` that the copy changed, re-run the named case, expect RED) runs the
  Guard Contract rows on every CI run, as in `legacy-cf-final-charge-13198.test.sh`. Reporter self-test
  plus a minimum-assertion floor before the verdict. Uses `mktemp -d` + `trap` cleanup; no network; no
  git; no real `gh`.

## Implementation Steps

1. **RED.** Write the suite first. Run it against the unchanged probe; T1 and T2 must fail (they see
   0), the others pass. Record the RED output. This run is mutation rows M1+M2 of the Guard Contract.
2. **GREEN.** Flip the two literals; rewrite the header. Re-run the suite: all cases and all in-suite
   mutation rows pass (each mutant is detected).
3. Register in `scripts/test-all.sh`; run
   `python3 scripts/regenerate-shard-manifest.py --incremental --write`; confirm the diff touches only
   the new suite's rows.
4. Run `bash scripts/followthrough-exec-bit.test.sh` and the sweeper suite's S2D-10 shape check
   (exec bit and shebang on the new file), plus `shellcheck` on both files.
5. Do not edit #9172 or any workflow. No dispatch.

## Test Scenarios

> **Superseded at PR review:** see §Review Amendments; the shipped probe and suite are authoritative. The table below is the plan-time case set (T1, T2, T4-T7, expected 2 for T5); the suite's `EXPECTED_RAN` is the current list.

Each case asserts the exact exit code, so together they prove "never 0, never 1" for every `exit`
statement in the probe (arm 1, arm 2, missing-tree guard, fall-through, xtrace refusal).

| # | Setup | Expected exit |
|---|---|---|
| T1 | stub `gh` prints `CLOSED`; **no** specs tree at all (also proves arm 1 runs before the tree guard) | 5 |
| T2 | `gh` prints `OPEN`; `specs/feat-x` + `specs/archive/20261101-120000-feat-x` | 5 |
| T4 | `gh` prints `OPEN`; `specs/feat-a` + `specs/archive/20261101-120000-feat-b` (no twin) | 2 |
| T5 | stub `gh` prints `NOT CLOSED` and exits 1; tree as T4 (pins the `^CLOSED$` anchor; the probe ignores `gh`'s exit status) | 2 |
| T6 | `gh` prints `OPEN`; `specs/` present, no `specs/archive/` | 2 |
| T7 | probe run under `"$BASH" -x`, stub printing `CLOSED` (so a missing refusal shows as 5) | 78 + stderr `refusing to run under xtrace` |

T5 matters: only an exact `CLOSED` line may fire arm 1 (the `grep -qi '^CLOSED$'` anchor); a
`gh` error or other state keeps NOT YET. Verified by the test-design reviewer on a scratch copy: a stub
printing `CLOSED` with exit 1 still fires, so the case must vary the output, not the exit status.
Cut at review (logic this PR does not change): the legacy dashed-stamp twin and the `^feat` filter.
**Superseded by the PR review (§Review Amendments):** the legacy-stamp twin is now case T3, and T5 now
expects 3.

## Guard Contract

> **Superseded at PR review:** see §Review Amendments; the shipped probe and suite are authoritative. The mutation matrix below is the plan-time battery (M5 was dropped, M4/M7 changed meaning); the suite's `EXPECTED_RAN` names the current rows (68 after the verification pass).

### Guard 1 — archive-kb-staged-rename-9136 exit-code suite

**Property.** The #9172 probe never exits 0 or 1, and exits 5 exactly when #7400 is closed or a
live∩archive spec twin exists (either stamp lineage), else 2, or 3 when #7400's state could not be read
and no twin exists (or 78 under xtrace). Amended at review: see §Review Amendments.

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

| M7 | drop the `^` anchor (`grep -qi 'CLOSED$'`) | RED (T5 sees 5) |

All rows run inside the suite via the `mutate` helper on every CI run; M1 and M2 are also the RED run
of Implementation Step 1.

**Harness rows.**

| # | Edit to the suite | Expected |
|---|---|---|
| H1 | stub dir dropped from `CASE_PATH` | FATAL at the `command -v gh` pre-check |
| H2 | a case body skipped (assertion count below the floor) | FATAL at the floor, never exit 0 |
| H3 | `mutate` helper's `sed` matches nothing (copy identical to the probe) | counted FAIL (`did not land`), suite exits 1 |
| H4 | must-PASS, non-canonical: probe copy with the dependency echo reworded after `dependency arm fired` | all cases green |

## Observability

```yaml
liveness_signal:
  what: scheduled-followthrough-sweeper comment on #9172 (NOT YET / ACTION REQUIRED heading)
  cadence: daily sweep
  alert_target: GitHub issue #9172 comment thread (operator notifications)
  configured_in: .github/workflows/scheduled-followthrough-sweeper.yml
error_reporting:
  destination: the sweeper's comment on #9172 plus the workflow run log
  fail_loud: an "ACTION REQUIRED (exit 5)" heading on #9172; a "CANNOT ESTABLISH (exit 3)" heading names a read it could not make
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

- [x] AC1: `grep -cE '^\s*exit 5( ;;)?$' scripts/followthroughs/archive-kb-staged-rename-9136.sh` prints `2`
      (the two arms), and
      `grep -vE '^\s*#' scripts/followthroughs/archive-kb-staged-rename-9136.sh | grep -cE '\bexit +(0|1)\b'`
      prints `0` (no exit 0 or 1 anywhere in code, including `&& exit 0` forms).
- [x] AC2: the header's exit-semantics block names 5, 2, 3 and 78, says the probe never exits 0 or 1, and
      no longer contains `0 = PASS` or `close this tracker`.
- [x] AC3: `bash scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` exits 0 with every case
      and every in-suite mutation row passing (case and row set as amended in §Review Amendments); the recorded RED run
      against the pre-change probe shows T1 and T2 failing.
- [x] AC4: the suite is registered in `scripts/test-all.sh` and has exactly one row in each of
      `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`
      (`grep -c archive-kb-staged-rename-9136` = 1 in each).
- [x] AC5: the new suite is committed 100755 and `bash scripts/followthrough-exec-bit.test.sh` passes.
- [x] AC6: no change to issue #9172, to any workflow file, or to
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

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "change its two `exit 0` arms (the dependency arm and the event-grep arm) to `exit 5`" [brief] | Files to Edit: probe arms 1 and 2 | mapped |
| 2 | "update the header's exit-semantics block to match" [brief] | Files to Edit: probe header rewrite | mapped |
| 3 | "update the matching test row" [brief] | Files to Create: new suite; Files to Edit: `scripts/test-all.sh` + both tsvs (no row existed; CTO ruling) | mapped |
| 4 | "Do NOT edit the #9172 issue directive" [brief] | AC6, Overview out-of-scope note | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/followthroughs/archive-kb-staged-rename-9136.sh` arm flips | asks 1 | asked |
| `scripts/followthroughs/archive-kb-staged-rename-9136.sh` header rewrite | asks 2 | asked |
| `scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` | asks 3 | asked |
| `scripts/test-all.sh` registration line | — | inferred — justification: `scripts/followthroughs/*.test.sh` is not in `SUITE_GLOBS`, so an unregistered suite never runs in CI and the test row ask 3 requests would be inert |
| `scripts/suite-shard-legs.tsv` / `scripts/suite-durations.tsv` rows | — | inferred — justification: the shard manifest must list every registered suite (regenerate-shard-manifest.py, ADR-240), or the registration in the previous row is unsharded |
| In-suite mutation rows (M1, M2, M4-M7) | — | inferred — justification: plan Phase 2.12 enforcement contract; without them a regression to `exit 0` in an untested arm shape stays green (sibling-suite precedent) |

### Split Assessment

- Subsystems touched: 1 — `scripts/` (follow-through probe tooling)
- Planned files: 5 | Estimated changed lines: ~150 (suite ~120, probe ~20, registration ~5)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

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

## Review Amendments (2026-12-01, PR #13308 review panel)

The eight-seat panel found no P1. Several P2/P3 findings shared one cause: the probe's
exit contract and the suite's verdict rested on the exit code alone. All were fixed inline:

- **Probe.** The rc-remapping EXIT trap now sits directly after the xtrace refusal
  (followthrough-convention.md notify-only rule; precedent `dispatch-recovery-sweeper-11211.sh`),
  so any status outside 2/3/5/78 becomes 3. #7400's state is allowlisted (`CLOSED` fires, `OPEN`
  measures); a failed or unrecognised read becomes `3 = CANNOT ESTABLISH` when arm 2 finds no twin,
  instead of a false NOT YET. Arm 2 no longer uses temp files, and a failed listing is 3. The header
  gains `CREDENTIAL POSTURE:` and a per-file `RETIREMENT:` line. The previous retirement pointer would
  have deleted `test-all.sh` and the two manifests.
- **Suite.** Cases T1-T7 (T3, the legacy dashed stamp, is new), T5 (gh fails → 3), T5b (unrecognised state → 3),
  T5c (gh fails, twin present → 5) and a static case S (one trap, directly after the refusal, no
  exec/kill). T2 now holds a multi-entry archive whose stamp order differs from name order. The stub `gh`
  logs calls and refusals. The verdict fails on a refused argv and on any `gh` call under xtrace.
  Twenty mutation rows were meant to prove each verdict clause fires. An exact row-set check sat
  beside the 30-assertion floor. Fix round 1 showed three clauses had no row; see below.

**Fix round 1 (targeted seats: code-quality, test-design, security; 2026-12-01).** No P1. The first
fix still judged parts of the evidence: an exit code without the line, a prefix without the cause,
and a column-0 trap count. Eleven probe mutations and three verdict clauses had no failing row. The
second fix:
- **Probe.** Every arm-2 stage runs under pipefail with its own `cannot` cause; grep's no-match (1)
  and the count's zero are measurements. `not_yet` takes the arm-2 reason, so the CANNOT line says
  what was established. The trap message no longer reports a signal death as "exit status 0", and the
  header says a signal death still reports 128+N.
- **Suite.**
  - The judge checks the full stdout line and the line count. It also checks stdout under xtrace, and
    an exit-code mismatch prints the first stdout line.
  - Case S pins the five opening code lines verbatim. It counts every `trap` word and denies quoted
    or path-qualified exec/kill.
  - `gh` argv is compared argument by argument.
  - `ls`, `sort`, `sed` and `comm` are failable pass-through stubs (cases T8-T9c), plus T6b (gh fails,
    no tree) and T10 (no live feat entry).
  - 53 rows. Each judge clause, and each reviewer survivor, was shown red by deleting or applying it on
    a sandbox copy, against a green control.

**Verification pass (test-design; 2026-12-01).** No P1. Two P2s were fixed:
- **Flake.** The failable stubs exited without reading their input. With SIGPIPE ignored, as on CI
  runners, the writer then hit EPIPE and printed to stderr, so the suite was red in 9 of 30 runs. The
  stubs now drain their input, and every probe run is made with SIGPIPE ignored. A /proc negative
  control checks that the setting is in effect. With the fix, 0 of 25 runs were red.
- **OPEN allowlist.** It could widen to `*OPEN*` or `OPEN|""` and the suite stayed green. Cases T5d
  (empty value, gh succeeds) and T5e (`OPENED`) now expect CANNOT ESTABLISH.

Five P3s were also fixed:
- A two-twin case (T2b) pins the count.
- T4's non-feat twin is `fix-feat-x`, so an unanchored filter goes red directly.
- `grep` is failable, at the live stage (T9d) and at the count (T9e).
- Failing stubs print an error on stderr, and the probe discards each stage's stderr. The tracker
  comment therefore carries only the CANNOT line.
- The shebang is pinned. `gh` must be called exactly once.

Each survivor was shown red against a green sandbox control. The suite now has 68 rows.

