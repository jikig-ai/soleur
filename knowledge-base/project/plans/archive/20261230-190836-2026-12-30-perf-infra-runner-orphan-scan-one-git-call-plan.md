---
title: "perf(infra): the untracked-suite scan reuses the runner's one git listing, and D10e3 stops flaking"
type: fix
date: 2026-12-30
slug: perf-infra-runner-orphan-scan-one-git-call
branch: feat-one-shot-report-orphans-one-git-call
issue: 13060
closes: 13060
refs: [11556, 14345]
lane: cross-domain
brand_survival_threshold: none
---

# perf(infra): the untracked-suite scan reuses the runner's one git listing, and D10e3 stops flaking

`report_orphans()` in `apps/web-platform/infra/run-registered-suites.sh` starts one `git cat-file -e "HEAD:$f"`
process per `*.test.sh` on disk (254 today). It runs at the end of every runner call and of every `--list`. The
runner has already read `git ls-tree -r HEAD` once, into `ALL_SUITES`, so the answer is in memory. Use it, and start
no git process in the scan.

The same PR applies the ready one-line fix for the flaky D10e3 row (#13060), and corrects the comments that
describe git commands the code no longer runs.

Spec lacks valid `lane:` (no spec.md) — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30. The change is small, so the halt gates were run and all pass, but the full agent fan-out was
not. Two review seats (correctness, simplicity) read the plan. `plan-sharp-edges.md` was screened, not read end to end.

- The scan needs no git call of its own: the runner's existing listing answers it.
- The rows, the runner change and six kinds of mutant were run on scratch copies. The full suite was not run; CI does that.
- Two guards outside Infra Validation constrain how the new rows are written (see Guard Contract).

## Research Insights

**Premise validation (2026-12-30, branch at 12ac4b8354).** #13060, #11556 and #14345 are open, with no closing PR. The
patch applies cleanly. The collision pre-check found no PR; its two hits are unrelated `test-all.sh` runs. All facts
in the brief hold, with one correction: with an **absolute** `SOLEUR_INFRA_DIR` inside the repo, today's code does not
compare paths correctly. It asks `HEAD:/abs/path`, never finds it, and reports all 254 suites as "NOT git-tracked".

**Measured on a scratch copy of the runner (operator machine, load about 17 to 20):**

| Case | Today | With the change |
|---|---|---|
| `--list`, wall time, 3 runs | 1.90 to 2.12 s | 0.07 to 0.08 s |
| `--list`, git processes | 256 | 2 |
| `--list`, output on the clean tree | reference | byte-identical |
| Absolute `SOLEUR_INFRA_DIR` inside the repo | 254 false reports | none |
| Staged, uncommitted suite (scratch repo) | reported | reported |
| Untracked suite (scratch repo) | reported | reported |
| `SOLEUR_INFRA_DIR` outside the repo | NOTE on stderr, no candidates | the same |
| `git ls-tree` fails | exit 2, "derived ZERO suites" | the same |

**CI baseline (timings artifact of `infra-validation.yml` on `main`).** `run-registered-suites.test.sh` took 122 s
(run 52785136088) and 143 s (run 52747879322). That suite calls `--list` with the live tree once in itself and once in
each of its 36 mutation children, plus 6 more times, so it pays the scan 43 times. It should gain the most. The
gain there is an expectation, not a measurement; AC7 measures it.

**D10e3.** Re-checked with SIGPIPE ignored, 40 streams each: the unfixed generator left "Broken pipe" text in 40 of 40,
the fixed one in 0 of 40. The rare 399 count did not appear in 40 tries; the patch message records it at 1 in 120
before and 0 in 200 after.

**Property list.** (P1) The scan starts a constant number of git processes. (P2) A suite on disk that HEAD does not
hold is reported, staged or not. (P3) A suite that HEAD holds is not reported, in relative or absolute spelling.
(P4) A git failure never reads as "no orphans". (P5) The mocked kernel log holds only the lines the mock means to write.

**Cut list.** A second `git ls-tree` plus `comm` → P1 → `ALL_SUITES` already holds that listing. A new "scan failed"
message → P4 → the runner already exits 2 when the listing is empty. A new suite → the T5 block already covers the scan.

**Learnings and rules applied.** `plan-sharp-edges.md` (screened by entry lead, relevant entries read): a slow test is
made faster, never given a higher bound; every command below was run once; a phrase-sweep AC excludes the plan.
`2026-10-02-early-exit-pipe-consumers-sigpipe-under-pipefail.md` describes the D10e3 class.

**Plan review (two seats: correctness, simplicity).** Nothing to cut from the runner change. Applied: wrapper shape, the
staging proof in T5g, the mixed candidate list in T5e, the message check in T5f, mutant 5, five more stale comments, and
firmer wording in AC2 to AC4 and AC6. Not taken: merging T5g into T5d, because each row names one behaviour to keep.

## Design

In `report_orphans()`:

```bash
  local f
  local -a orphans
  local -A in_head=()
  for f in "${ALL_SUITES[@]}"; do in_head["$f"]=1; done
  # ... the candidate branches stay as they are; only the per-candidate test changes:
      [[ -n "${in_head["${f#"$ROOT"/}"]:-}" ]] || printf '%s\n' "$f"
```

`ALL_SUITES` is assigned once, in both arms, and never filtered (the shard and the exclusions use other arrays).
A git failure gives an empty listing, and the existing "derived ZERO suites" check stops the run with exit 2 before
the scan. If git ever returned a partial listing, the missing suites would be reported, not hidden.

| Option | Verdict |
|---|---|
| Reuse `ALL_SUITES` | Chosen. No extra process, no new failure path, and it matches the function's own definition: "suite files on disk that the glob did NOT derive". |
| `git cat-file --batch-check` once | Works, but needs its own exit-code and line-count checks for P4. |
| Second `git ls-tree` plus `comm` | Repeats a call the runner has already made. |

**Differences to accept. Only the first can happen in normal use:**

- The scan at the end of a full run now compares with HEAD as it was at the start. A suite committed while a long local
  run is going is reported once as untracked. That run did not execute it either.
  The reverse is silent: a suite dropped from HEAD during the run but left on disk is not named until the next run (found
  in review).
- (Closed in review.) `SOLEUR_INFRA_DIR=./apps/...` would have reported every suite as untracked, because `find` keeps
  the `./` and git drops it. The lookup now strips it, and T5d covers that spelling.
- A tracked suite with a non-ASCII name would now be reported. Git quotes such names, so the runner never derives the
  suite; today that is silent. No such file exists.
- `INFRA_ORPHAN_LIST` with real entries plus an **outside** `SOLEUR_INFRA_DIR` compares against the fixture's `find`
  listing, not HEAD. Every caller that sets the seam uses the in-repo directory, or `/dev/null`.

## Files to Edit

- `apps/web-platform/infra/run-registered-suites.sh`
  - `report_orphans()`: the design above.
  - The comment block above it: say the scan compares against the `git ls-tree HEAD` listing; drop
    `git ls-files --error-unmatch` and "git ls-files returns tracked files only".
  - The header entry for `SOLEUR_INFRA_DIR`: "in-repo = git ls-files" becomes `git ls-tree HEAD`.
  - The comment in the outside-directory branch: "has no index to consult" becomes "has no HEAD listing to consult".
- `apps/web-platform/infra/run-registered-suites.test.sh`
  - New rows T5d to T5g (see Guard Contract), after T5b, only in the parent run (`SOLEUR_MUTATION_CHILD` unset), so the
    36 mutation children do not pay for them. They cost 0.5 s once.
  - Parent anti-vacuity floor 136 → 140, with one comment line. The child floor stays 80.
  - T5 comment: the scan compares with HEAD's listing, it does not `git grep` basenames.
  - `CORPUS` comment: drop "93 `git grep` calls", "~3.2s" and "7 mutation children". The seam stays there for another
    reason: the `sed` below it would also match the two-space-indented lines of the untracked report.
  - T7 comment on `sleep 1`: drop "7 mutation children" and "every second costs 8"; there are 36 children now.
  - T2b oracle comment: "the SUT's own `git ls-files`" becomes `git ls-tree`.
- `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh`
  - Apply `/tmp/claude-1000/s/170182564452/scratchpad/13060.patch`. If the file is gone, the change is: add
    `2>/dev/null` to `yes "$pad_line"`, plus its one-line comment naming #13060.
- `scripts/lint-orphan-test-suites.sh`
  - Comment only: reason (2) for `INFRA_ORPHAN_LIST=/dev/null`, "It costs per-candidate `git` calls", becomes false with
    this PR. Review found reason (1), the double count, false as well: the lint reads only the `Derived` and `SKIP`
    lines. The comment now says that nothing there reads the section.

No new suite, no table edit, no change to a timeout or bound.

## Implementation Phases

1. **RED.** Add T5d to T5g and the new floor. On the unchanged runner, T5d and T5e must fail; T5f and T5g pass because
   they pin behaviour that must stay.
2. **GREEN.** Change `report_orphans()`. Run the four rows against the runner, the runner at the merge base and the mutants
   below. Run them as an extracted block, not through the full suite, and put the result in the PR body.
3. **D10e3.** Apply the patch.
4. **Comments.** Correct the ones listed above.
5. **Checks.** Locally only light guards, one at a time: `bash -n`, `shellcheck` on the changed files, `--list`,
   `suite-bounds-ratchet.test.sh`, and
   `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` on the changed test files. The full `run-registered-suites.test.sh` and the `ci-deploy` suites run in CI.
6. **After the merge.** Comment before and after numbers on #11556 and say plainly what the CI times show (AC7).

## Guard Contract

### Guard 1 — T5 rows for the untracked-suite scan

**Property.** The scan reports exactly the candidates that HEAD does not hold, and the number of git processes it
starts does not grow with the number of candidates.

**Assembly.** `report_orphans()` is the only place that decides the question. It has two call sites (`--list` and the
end of a run) and one source of truth, `ALL_SUITES`, filled at one site with two arms. Candidates enter by three
branches: the injected list, the outside-directory NOTE, and `find`.

**Threat model.** Accidental drift. Someone who edits both the runner and these rows to hide a suite is out of scope.

**Rows.**

- T5d: a `find` stand-in, first on `PATH`, prints the candidates, so this row covers the real scan without a file in the
  live directory. They are one committed suite in relative, absolute and `./` spelling, one privileged and one dedicated
  suite (derived but not executed here), and an uncommitted file in the suite's temp directory that has the basename of
  the committed one. The report must say 1 suite and name that file.
- T5e: a `git` wrapper first on `PATH` counts calls. The count for 1 tracked plus 1 untracked candidate must be above
  zero and equal to the count for 20 plus 20. Both kinds are needed: a call made only on a hit, or only on a miss, would
  otherwise get through. Each run must also exit 0, count its untracked candidates and name every one (added in review:
  mutants 7, 8 and 10 passed all six rows before).
- T5f: the same wrapper makes `ls-tree` fail. `--list` must exit 2 and print "derived ZERO suites", because the runner
  uses exit 2 for other refusals too.
- T5g: the fixture is staged in a **private copy** of the index (`GIT_INDEX_FILE` in the suite's temp directory). The row
  first proves the staging worked (`git ls-files -- <fixture>` prints it), then requires the report. The live index and
  tree are not touched (#7376).

**Two shapes to keep, or other guards go red.** Write the wrapper with a quoted heredoc, not `printf`: the `printf` form
adds a site to the exact count in `fixture-relative-assert.baseline.txt` (measured: the scanner finds none in the heredoc
form). Keep `GIT_INDEX_FILE=... git update-index ...` on one line: `fixture-env-adoption.test.sh` treats `git` at the
start of a line as an unprotected write.

**Mutation matrix.** Each was run on a scratch copy; the named row went red (T5e also goes red for some of rows 7 and 11).

| # | Mutation | Red row |
|---|---|---|
| 1 | Remove the `$ROOT/` strip | T5d |
| 2 | Look nothing up, so every candidate is reported | T5d, T5e |
| 3 | Return early, so nothing is ever reported (the scan's own dispatch) | T5a, T5b, T5d, T5e, T5g |
| 4 | Derive from `git ls-files` (the index) instead of `git ls-tree HEAD` | T5f, T5g |
| 5 | Fall back to `git ls-files` when `git ls-tree` fails | T5f only |
| 6 | Add a git call for each untracked candidate, or for each tracked one | T5e |
| 7 | Fill the lookup from `SUITES` (the execute set), alone or with the dedicated suites, instead of `ALL_SUITES` | T5d |
| 8 | Look up the basename instead of the path | T5d |
| 9 | Remove the `./` strip | T5d |
| 10 | Print only the first untracked suite, or a fixed count of 1 | T5e |
| 11 | Fill the lookup from the files on disk (`find`), or test only that the file exists | T5d |

**Harness rows.** Removing one of the four rows drops the parent count below the floor of 140. The must-pass input that
is not the canonical one is the absolute or `./` spelling in T5d. T5e requires a count above zero, so a wrapper that is never
called fails it. A corrupt private index fails T5g (measured).

**Anchor.** The rows compare with the repository's real HEAD, not with a stored value.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A contributor could miss the note that a local
  suite is not committed, or see a false one. The note is advisory and never changes the runner's exit code.
- **If this leaks, the user's data is exposed via:** no path. The change reads file names in the repository.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change is confined to a test runner's advisory report and a test mock.
- `threshold: none, reason: only a test runner's report and a test mock under apps/web-platform/infra/ change, and nothing deployed reads them.`

## Observability

```yaml
liveness_signal:
  what: "the runner's 'Derived N registered infra suite(s)' line and its untracked-suite NOTE"
  cadence: "every runner call and every --list"
  alert_target: "the Infra Validation job log and its check on the PR"
  configured_in: ".github/workflows/infra-validation.yml"
error_reporting:
  destination: "Infra Validation job result on GitHub"
  fail_loud: "exit 2 with 'FATAL: derived ZERO suites' when git cannot list HEAD"
failure_modes:
  - mode: "the scan reports nothing, or reports tracked suites"
    detection: "rows T5a, T5b, T5d and T5g in run-registered-suites.test.sh"
    alert_route: "red Infra Validation leg on the PR"
  - mode: "a git call per suite comes back"
    detection: "row T5e"
    alert_route: "red Infra Validation leg on the PR"
logs:
  where: "GitHub Actions job log and the suite-timings-infra artifacts"
  retention: "GitHub's retention for this repository"
discoverability_test:
  command: bash apps/web-platform/infra/run-registered-suites.sh --list
  expected_output: "Derived"
```

## Open Code-Review Overlap

#14354 (a suite that exits 0 early still grades PASS) names `run-registered-suites.sh`. **Acknowledge:** it is about how
the runner grades suites, not about the untracked scan, and needs its own change. It stays open.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "one git call instead of one per suite" | `report_orphans()` change; T5d to T5g | mapped |
| 2 | "the one-line fix for the flaky D10e3 row (#13060)" | `ci-deploy-test-01-bootstrap-and-mocks.sh` | mapped |
| 3 | "Correct them." (stale comments) | comment edits in both runner files | mapped |
| 4 | "comment before and after numbers on #11556" | Phase 6, AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `report_orphans()` change | "check whether that result can be reused before adding a second call" | asked |
| D10e3 patch | "the fix is ready as a patch" | asked |
| Comments at the CORPUS mapfile, T5 and above the function | "Correct them." | asked |
| Header entry, T2b, T7 and outside-directory comments | — | inferred — justification: the same kind of stale claim, in the same two files |
| Comment in `scripts/lint-orphan-test-suites.sh` | — | inferred — justification: this PR makes it false |
| T5d to T5g and the floor | "Behaviour to keep" | inferred — justification: no row today covers a tracked candidate, a staged suite or the number of git calls |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `scripts`
- Planned files: 4 | Estimated changed lines: about 80
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1: `git grep -n 'cat-file' -- apps/web-platform/infra/run-registered-suites.sh` finds nothing.
- [x] AC2: `bash apps/web-platform/infra/run-registered-suites.sh --list` prints the same bytes as the runner at the merge base
  does on the same clean tree.
- [ ] AC3: rows T5d to T5g pass. T5d and T5e fail on the runner from the merge base. Each mutant turns its named row
  red. The PR body holds the result of that extracted-block run.
- [x] AC4: `git grep -n -e 'error-unmatch' -e 'git ls-files returns' -e 'in-repo = git ls-files' -e "own .git ls-files" -e '93 .git grep' -e '3\.2s' -e 'git grep. for each' -e '7 mutation children' -e 'no index to consult' -- apps/web-platform/infra/run-registered-suites.sh apps/web-platform/infra/run-registered-suites.test.sh`
  finds nothing, and `git grep -n 'per-candidate .git' -- scripts/lint-orphan-test-suites.sh` finds nothing.
- [ ] AC5: the padding line in `ci-deploy-test-01-bootstrap-and-mocks.sh` reads
  `yes "$pad_line" 2>/dev/null | head -n 40000`, and `ci-deploy-kernel-denial.test.sh` passes in CI.
- [ ] AC6: no timeout, bound or `suite-*.tsv` file changes, and Infra Validation and the required
  `test` check (which runs `fixture-relative-assert.test.sh` and `fixture-env-adoption.test.sh`) pass on the PR head.
- [ ] AC7 (after the merge): #11556 carries a comment with the CI time of `run-registered-suites.test.sh` before
  (122 and 143 s) and after, from the timings artifacts. It quotes two or more after-runs and
  claims no CI gain that they do not show: the first after-run took 129 s, inside the spread of the two before. #13060 is
  closed.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change.

## Out of Scope

Each is its own later PR and already has an issue: #14480, #14955, #12090, #13852, #11679.
