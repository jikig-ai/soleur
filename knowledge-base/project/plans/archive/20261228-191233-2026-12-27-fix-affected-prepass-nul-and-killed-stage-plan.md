---
title: "fix: the affected pre-pass loses edges when a file holds a NUL byte or a tool is killed"
type: fix
date: 2026-12-27
slug: fix-affected-prepass-nul-and-killed-stage
branch: feat-one-shot-14651-affected-prepass-nul-and-killed-stage
issue: 14651
closes: 14651
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix: the affected pre-pass loses edges when a file holds a NUL byte or a tool is killed

## Enhancement Summary

**Deepened on:** 2026-12-27. All halt gates pass. Five reviews of the plan (advisor, simplicity, flow, architecture, sharp edges) were applied first. The deepen pass then used three more: test design, observability, and a check of every claim against the code. The full list of review agents was not run: the change is internal shell code, and Rails, database, TypeScript, UI and deployment reviewers have nothing to read in it.

What the deepen pass changed:

1. **The message now depends on the cause.** A killed tool says "run it once more". Any other status says "run it once more; if the same status and file come back, fix that first", so nobody commits in a loop that starts the full battery each time (G1, amended by G1-r).
2. **The last failing stage is reported, not the first,** because a `grep` in front of a broken `sed` can die of SIGPIPE and hide the real fault (G1).
3. **Three planned rows would not have tested anything** and were rebuilt: feed 1's `-a`, the no-temp-space row, and the reason list. Seven promised behaviours had no row and now have one.
4. **Receipt mode with a missing helper** would have printed a wrong class with exit 0. It now checks for the helper first.
5. **The comparison may list gained probes and reads,** and the checker itself refuses every loss (G2).

## Overview

`scripts/test-all.sh` works out which test suites a change can break. It reads each file with four `grep` calls, two of them with a second tool behind them (the "feeds"), and turns the matches into edges. Two faults make it miss edges without saying so:

- `grep` treats a file with a NUL byte as binary and prints no matches.
- When `grep`, `sed` or `sort` is killed, the empty output looks like "no match". The shorter answer is then saved in the derive cache, and from there can reach the shared selection cache.

After this change a broken tool makes the run fall back to the full battery and save nothing from the failed read, and files with a NUL byte are read like any other. The same pull request fixes the start-up stop on bash 3.2, an unquoted `cd` target, and the wording errors listed in the issue.

This plan changes which edges are found, so it needs proof. The full list of expected differences is written down before the comparison runs, and any other difference stops the merge.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise validation

- #14651 is open and no merged pull request closes it. #14605, which filed it, merged on 2026-12-25. The collision check found only this branch's own draft, #14833.
- All cited code is on `origin/main` at `254bbb0db0`.
- **One premise was wrong.** The issue says two suites reach a NUL file. It is four: the two others are declined under the `README.md` probe, so the count missed them.
- **One claim in the issue is incomplete.** `$BASHPID` is only the first of three things bash 3.2 lacks in that function. `declare -g` and `exec {fd}<` fail next.

### Property list

1. A tool that fails while a file is read never produces a narrower selection, in this run or a later one.
2. A NUL byte in a file does not hide its edges.
3. A line that is not an assignment never enters the variable map.
4. "Is this path in the diff?" does not depend on a tool or a temp file that can fail.
5. The runner starts on bash 3.2.
6. The recorded text (ADR, learning, skill references, archived paths) says what was measured.

### Cut list

- In-band trailer after each feed: buys property 1, but is lost under `set -e` when `grep` finds nothing. Command substitution covers it.
- Here-string plus a "loop body ran" check: covered by the array split, which needs no temp file.
- Retry after a killed tool: ruled out (D32, E4). Falling back to the full battery is the answer.
- Schema bump of either cache: the derive key already hashes the changed code, and the selection key already hashes the tree.
- Full port of the scratch allocator to bash 3.2: a version check buys property 5.
- A new mode in `scripts/affected-prepass-bench.sh` for listed differences: one change needs it, so a small script beside the list is enough.

### Measured (2026-12-27, bash 5.3.20 and bash 3.2.57)

| Question | Result |
|---|---|
| Tracked text files with a NUL byte | 5; one also holds invalid UTF-8. No NUL-free file has invalid UTF-8 |
| Suites that reach one, over all 923 registrations | 4, all through `apps/web-platform/test/infra/vector-pii-scrub.test.sh`: `scripts/ci-kb-archive-gate`, `scripts/ci-parked-hold`, `scripts/lint-orphan-test-suites-mutations-a`, `scripts/lint-orphan-test-suites-mutations-b` |
| Effect of `grep -a` | One file gains one edge, `^apps/web-platform/`. All four suites already have it. Four of the five files gain probes (28, 13, 13 and 1 lines); none loses one |
| Effect on the printed stream | Two rows (`…-mutations-a`, `…-mutations-b`) list the same 205 edges with that edge at position 25 instead of 78. No class or selected bit changes |
| Ruled design against today's code, 213 files (every 12th reached file, all five NUL files, all 37 files with an unquoted `cd`) | Differences only in four NUL files. The 37 `cd` files are unchanged |
| CPU cost, same 213 files, two runs each | today 36.7 and 34.3 s, ruled design 36.4 and 34.9 s |
| Today, `R="$(cd lib && pwd)"; bash "$R/x.sh"` from `app/deep/` | finds `app/deep/x.sh` (wrong file). With the trim only, the `2>/dev/null` spelling is still wrong. With the redirect strip both give `lib/x.sh`, on both bashes |
| Today, `_diff_edge_hit 'glob:scripts/*.sh'` with a 4,000-line diff and no temp space | "not touched" for a changed path, on both bashes. With the array split: "touched" |
| A killed `tr` under the runner's own options | the runner ends with status 137 and no reason. The derive suites run without `-e` and would show a wrong name instead |
| A line whose name part is no identifier | never passes the feed 2 `grep`, with or without `-a`, in three locales. The name check of issue item 2 is therefore a belt, and its rows need a stand-in that prints every line |
| The feed shape of Phase 2 step 3 under `scripts/lint-shell-capture-exit.py` | no finding |
| `source lib/x.sh` in a NUL file with `-a` missing only from feed 1 | the edge is still found, by feed 3. A `load '<file>'` or `import … from` line loses it |
| A 4,000-line here-string under `ulimit -f 0` | ends the shell with status 153. After `trap '' XFSZ` it fails quietly with status 1 |
| Unset `$BASHPID` on bash 5 with `set -u` | `scratch-root.sh: BASHPID: unbound variable`, so a CI row can fail first |
| Start on 3.2.57 with a version check | the runner enumerates all 923 registrations. A full run there was not tried |

The five text corrections were checked at the stated commits:

| Correction | Check |
|---|---|
| Nine K rows have a mutation, not all 17 | `measurements.md` of #13221: K1 to K4, K7, K9, K10, K16, K17 |
| "75 tracked files" | `git grep -lE '\$\(cd -P "' 28d3d8c79c` lists 148. That commit is on #14605's branch, not on `main`; the merge commit `8b03f909af` lists 149. The learning names both |
| "five prefilters had no row" | six: `$(dirname "$`, the double pipe between blanks, two on `$(cd`, `$`, and no-slash-and-a-dot |
| `git check-ignore -z --stdin` stops on more than `:!` | status 128 on `:!foo`, `:^y`, `:(exclude)foo`, `:(glob)x`, and also on `../../outside`, `/etc/passwd` and an empty path; `:/x` is accepted (git 2.56.1) |
| Old paths in archived files | three lines: `tasks.md` line "Plan:", `session-state.md` line "Plan file:", and the `measurements.md` line of the archived plan |

### Relevant learnings

- `knowledge-base/project/learnings/2026-12-24-none-found-came-from-a-scan-that-had-stopped-early-and-the-prefilters-had-no-guard-row.md`: read a scan's exit status; every cheap string test needs its own row.
- `knowledge-base/project/learnings/2026-10-08-a-pipe-tail-swapped-for-a-command-substitution-aborts-mute-and-the-green-suite-ran-on-a-newer-toolchain-than-ci.md`: moving a pipeline into `$(...)` can end a `set -e` script in silence. Every capture here has an `||` arm, and rows run with `-e` on.
- `knowledge-base/project/learnings/2026-10-22-a-stub-refusal-the-sut-swallows-and-a-ruling-whose-flip-clause-fired.md`: a stand-in must log that it ran where the code under test cannot hide it.
- `knowledge-base/project/learnings/test-failures/2026-12-21-selection-cache-seed-flag-drift-and-unset-array-under-set-u.md`: the selection key contains `$-`, so the split helper must put the `f` option back exactly.
- `knowledge-base/project/learnings/2026-09-10-six-instruments-reported-could-not-measure-as-clean.md`: a new reason code needs every consumer checked.

### Conventions

Local runs go through `systemd-run --user --scope` with 2 cores and 4 GB. New shell code in the runner stays valid on bash 3.2. Row counters (`MIN_CASES`) move with the rows.

No external research was done: this is internal bash with strong local tests. The registry overlap search was skipped for the same reason; no published skill edits this repository's runner.

## Research Reconciliation — Issue vs. Codebase

| Issue says | Reality | Plan response |
|---|---|---|
| Two suites reach a NUL file | Four | Declared difference list names all four; the comparison uses a probe that declines none |
| `scratch-root.sh` fails on `$BASHPID` | Three constructs fail | Version check before the first of them |
| Trim the trailing space, or state a limit | The redirect spelling breaks too | Strip both, with a row each |
| Read the status of the four feeds | `tr`, `sed` and two `grep` calls outside the feeds have the same fault; two loops in `_diff_edge_hit` answer "not touched" when a temp file fails | In scope (rulings E3 and E7) |
| `--leaf-files` bench is the contract for a changed selection | That mode only allows lost edges for leaf files, so it cannot describe this change | A third way to certify, added to ADR-242 |

## Implementation Phases

The phases are commits. The order matters: the list of expected differences exists before any comparison, and the change that must alter nothing is proved apart from the change that alters something.

### Phase 1: commit the declared differences and the checker

1. In the spec directory add `declared-differences.tsv` (one row per file or label: what changes, from what, to what) and `check-declared.sh`.
2. `check-declared.sh` takes two result files and the list. It passes only when the differences found equal the list exactly. A listed difference that does not appear is a failure. Allowed when listed: gained edges, probes and reads, order changes, and a bit going from 0 to 1. A lost edge, probe or read, a changed class, or a selected bit going from 1 to 0 is refused even when listed: a lost probe or read would keep an old cache record valid after its input changed. The checker enforces this itself and does not trust the list (G2).
3. Try the checker on five small made-up inputs before using it: equal to the list, one extra difference, one missing difference, one listed lost edge, one listed lost probe. Only the first passes.

Declared for commit 2, and nothing for commit 1:

| Kind | Where | Difference |
|---|---|---|
| edge gained | `vector-pii-scrub.test.sh` | `^apps/web-platform/` |
| probes gained | `vector-pii-scrub.test.sh`, `byok-buffer-refactor.test.ts`, `soleur-go-runner.test.ts`, `dockerfile-copy-dockerignore-parity.test.ts` | the exact probe lines, taken from the prototype |
| order only | `scripts/lint-orphan-test-suites-mutations-a`, `…-b` | same edge set |

### Phase 2: commit 1, nothing changes on a healthy run

Write the failing rows first, then the code.

1. **Split helper.** In `scripts/lib/affected-glob.sh` (already loaded by the runner and every derive harness, and already in the cache key) add `_affected_split <text> <separators>`: local `IFS`, `set -f`, `_ASL=($1)`, then `set +f` only when `f` was off before. Add the name to the runner's `unset -f` line and to the `_AFF_LIB_OK` test, so a missing helper reads as `index-missing` in the walk. Receipt mode runs outside that test, so there a missing helper takes the `ERROR:` arm of step 8.
2. **Broken mark.** Between `_AC_CLASS=""` and the end of `_affected_derive` (the text every harness extracts and the cache key covers) add the variable `_AFF_FEED_BROKEN=""`, the function `_affected_feed_broken <file or label> <status>` and the function `_affected_feed_rc`. The mark stores the first name and status in that one variable, which nothing clears. The name is cleaned as in `_aff_runner_banner`: every character outside `A-Za-z0-9_./:-` becomes `?` (the colon stays, for `label:`), and the length is capped. The mark also sets `_ADC_REC_BAD=1`, appends `unrecordable` to `_ADC_REC_PROBES` while recording (with a comment that the walk stops first today and why the line stays, F4), and returns 0. It prints nothing, because its caller's stderr is closed. `_adc_store` needs no edit. All of this runs in the runner's own shell, never in a subshell, so the variable reaches the walk. **Changed after the review (ruling F4-r):** the mark sets neither `_ADC_REC_BAD` nor `unrecordable`; `_adc_store` tests `_AFF_FEED_BROKEN` instead, as Guard 1's Assembly and its row 7 say.
3. **Four feeds** in `_affected_file_edges_uncached`. Shape (feed 1; the others follow it):

   ```bash
   { _feed="$(grep -hE '<pattern>' "$_f" | sed -E <program>
       _affected_feed_rc "${PIPESTATUS[@]}")" || _affected_feed_broken "$_f" "$?"; } 2>/dev/null
   _affected_split "$_feed" $'\n'
   for _p in ${_ASL[@]+"${_ASL[@]}"}; do _affected_edge_token "$_p"; done
   ```

   `_affected_feed_rc` returns 0 when the first status is 0 or 1 and every later one is 0; otherwise it returns the bad status of the **last** bad stage. When `sed` or `sort` stops early, the `grep` before it can die of SIGPIPE (141), and the first bad status would hide the cause (G1). A feed with only a `grep` uses the same helper with one status. The outer redirect hides `grep`'s own messages and bash 5's "ignored null byte" warning. This shape was run on 5.3 and 3.2.57 with statuses 0, 1, 2 and 137 in the first and the last stage. The list in `for` is expanded once, so a nested call may reuse `_ASL`.
4. **Memo replay** in `_affected_file_edges`: use the split helper in place of the here-string.
5. **Other tools in the span** (E3): `${x//.//}` in place of the two dot `tr` calls; `|| _affected_feed_broken` on the label `tr` (name: `label:<label>`) and on the path `sed` (name: `${_f:-unknown}`; also leave that loop); and the split helper in place of the `read -ra … <<<` that splits a line into words. After this the span holds no here-string at all.
6. **Assignment names** (issue item 2): before the fast path is taken, `case "$_an" in ''|[!A-Za-z_]*|*[!A-Za-z0-9_]*) _an=" " ;; esac`, so a line whose name part is not an identifier goes to the regexes.
7. **Selection walk.** Right after each classify, a set mark assigns `_aff_fallback="extraction-failed"` and leaves the loop. One shared test on `_aff_fallback` skips both the zero-selected refusal and the registration-only checks, and `_aff_ready` stays 0, so the existing fallback block prints the reason and the run degrades to the full battery. Relevance declines still apply, as for every other reason. When `SOLEUR_SUBAGENT=1` or a sibling full run is present, the run instead exits 4 and nothing ran; only the sibling case can be waited for.

   The record on stdout carries the cause, because several readers drop stderr: `AFFECTED_FALLBACK<TAB>reason=extraction-failed<TAB>status=<n><TAB>at=<file or label>`. `AFFECTED_SUMMARY` is unchanged. One stderr line, printed where the walk stops and so before any refusal, names the file or label, the status and the action (G1):

   | Status | Text | Under staged scope also |
   |---|---|---|
   | 129 to 192 | "killed by signal `<n>`; not caused by the diff; run the same command again, once. If it repeats, the machine is probably short of memory: wait for the other runs." | "nothing is wrong with the commit; stop this run and commit again" |
   | any other (ruling G1-r, 2026-12-28) | "could not be read or processed (status `<n>`); run the same command once more. If the same status and file come back, it is a real fault, and every run selects the full battery until it is fixed: check that file or label, that grep, sed, sort and tr work, free memory, and space in the temp directory." | "stop this run and commit again, once; if the same status and file come back, fix that first" |

   The stderr lines must not contain `AFFECTED_FALLBACK`, `AFFECTED_UNRESOLVED`, `[FAIL]`, `[KILLED]`, `command not found` or `mise ERROR`: `battery-refusal-wait.sh` scans the whole log and would stop waiting.
8. **Receipt mode.** `_affected_emit_receipt` first tests `declare -F _affected_split`. If it is missing it prints `ERROR: affected derive failed: _affected_split is not defined` and exits 2; without this test it would print a wrong class with exit 0. After classifying, a set mark prints one line on stdout and exits 2: `ERROR: affected derive failed: status <n> while reading <file or label>; the --print-affected-set flag is present and no classification is wrong; <text from the table in step 7>`. The linter keeps only stdout, shows lines that start with `ERROR:`, and prints its own advice to restore the flag above them, so the line must say that this advice does not apply.
9. **Runner in the diff** (E3): two `[[ "$_diff_names" == *'…'* ]]` tests in place of the two `grep -qF` calls. Update the three tests that read that text: `scripts/test-affected-derive.test.sh` (`_fb_lits`, which must still fail when it extracts nothing), `scripts/test-all-group-affected.test.sh` and `plugins/soleur/test/fanout-suite-scope.test.sh`.
10. **`_diff_edge_hit`** (E7): both `glob:` loops use the split helper. Extend the fail-wide test to both functions: `declare -F _affected_glob_split _affected_split >/dev/null || return 0`. Today it asks only for the first, so an older lib would make a changed path read as "not touched".
11. **Reason consumers.** Add `extraction-failed` to the waitable arm and the header comment of `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`, to ADR-196's waitable-class line, and to the `rc=4` paragraph in `plugins/soleur/skills/work/SKILL.md`: its list of causes becomes "`extraction-failed` prints its file, status and remedy: follow that line before any override; other reasons as printed". That file has 13 bytes left under its ceiling of 359,189, so the paragraph must end at least 37 bytes shorter than it is now. The other lists of reasons (`ship/SKILL.md`, the commit-hook paragraph in `work/SKILL.md`, two comments in `plugins/soleur/scripts/grok-pre-push-gate.sh`) are examples and stay as they are. In `scripts/test-all-affected.test.sh` the failure text of row `q4` prints the `AFFECTED_FALLBACK` line and that of row `d` prints the `ERROR:` lines, because both rows drop stderr; no assertion changes. **Changed after the review:** both skill files were edited after all; `affected-gate-contract.md` owns the next step for this reason and they point to it.
12. **bash 3.2 start-up** (issue item 5) in `soleur_scratch_session_begin`: first a check that returns 1 with one note below bash 4.2, then the subshell check with `${BASHPID:-}`. All production callers already continue on a non-zero return.
13. **Selection-cache hit** (F2) in `_sc_lookup`: capture the body with `|| return 1`, return 1 when it is empty, then print it with `printf '%s\n'`. A healthy hit stays byte-identical.
14. The comparison against the merge-base (Verification 4) runs after the last code change. The difference must be empty.

### Phase 3: commit 2, the declared change

1. Add `-a` to the four feed `grep` calls (issue item 1).
2. Trim the captured `cd` target and strip a trailing `2>/dev/null` (issue item 3).
3. Remove the `grep -a` stand-in from rows P1 and P2, which now test the runner's own flag, and correct the comment above P2 that says `grep` drops the line.
4. The comparison against commit 1 with `check-declared.sh` runs after the last code change (Verification 4).

### Phase 4: records and wording

1. ADR-242: see the section below.
2. `scripts/test-affected-derive-cache.test.sh`, row T23: say that it can only fail on bash 3.2.
3. The five text corrections. Edits in `plan-sharp-edges.md` and `work-test-harness-sharp-edges.md` stay on the one bullet each, because #14790 edits the first file.
4. Search for an open issue on the unread git statuses in the diff assembly (E8). If there is none, file one with the five sites (`|| true` on three `--name-status -M` reads, one of them the staged one, and two `ls-files --others` reads) and why it matters: a failed read narrows the diff, against ADR-242 decision 3. The same issue carries F3: `audit-suite-reads.sh --cover-from-selection` must refuse a summary that does not end in `fallback=none`; this change adds one more reason that can trigger it.

## Files to Edit

- `scripts/test-all.sh`
- `scripts/lib/affected-glob.sh`
- `scripts/lib/scratch-root.sh`
- `scripts/lib/test-selection-cache.sh`
- `scripts/test-affected-derive.test.sh`
- `scripts/test-affected-derive-cache.test.sh`
- `scripts/lib/test-selection-cache.test.sh`
- `scripts/test-all-group-affected.test.sh`
- `scripts/test-all-affected.test.sh` (failure text of two rows)
- `plugins/soleur/test/fanout-suite-scope.test.sh`
- `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`
- `plugins/soleur/test/ship-battery-refusal-wait.test.sh`
- `tests/scripts/test-scratch-session.sh`
- `plugins/soleur/skills/work/SKILL.md` (one paragraph, which must get shorter)
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`
- `knowledge-base/engineering/architecture/decisions/ADR-196-full-gate-refusal-binds-to-a-measured-condition.md`
- `knowledge-base/engineering/architecture/decisions/ADR-250-ownership-keyed-scratch-reclamation.md` (one sentence)
- `knowledge-base/project/learnings/2026-12-24-none-found-came-from-a-scan-that-had-stopped-early-and-the-prefilters-had-no-guard-row.md`
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md` (one bullet)
- `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md` (one bullet)
- `knowledge-base/project/specs/archive/20261224-222836-feat-one-shot-13221-faster-suite-selection/tasks.md` (one path)
- `knowledge-base/project/specs/archive/20261224-222836-feat-one-shot-13221-faster-suite-selection/session-state.md` (one path)
- `knowledge-base/project/plans/archive/20261224-222836-2026-12-23-perf-affected-prepass-cpu-cost-plan.md` (one path)

**Not touched:** anything under `apps/web-platform/infra/`, the shard duration tables (`scripts/suite-durations*.tsv`, `scripts/suite-shard-legs.tsv`), and `scripts/lib/test-affected-paths.sh`. No new suite is registered, so none of them needs an edit.

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-14651-affected-prepass-nul-and-killed-stage/declared-differences.tsv`
- `knowledge-base/project/specs/feat-one-shot-14651-affected-prepass-nul-and-killed-stage/check-declared.sh`
- `knowledge-base/project/specs/feat-one-shot-14651-affected-prepass-nul-and-killed-stage/measurements.md` (created before the first comparison)

## Open pull requests that overlap

As read on 2026-12-27. Read them again at every merge of `main`.

| PR | Same file | Conflict risk |
|---|---|---|
| #14826 | `scripts/test-all.sh`: one `run_suite` line near the web1 quiesce suites | None expected; it is about 2,300 lines from the nearest edit here. It changes the set of registrations, so the comparison runs again if it merges first |
| #14800 | `scripts/lib/test-affected-paths.sh` | This plan does not edit that file. It changes declared edges, so the comparison runs again if it merges first |
| #14790 | `plan-sharp-edges.md`: adds one bullet near line 415 | None expected; this plan edits line 10 |
| `feat-one-shot-14478-full-shard-reprice` (draft) | shard duration tables | This plan does not edit them |

## Open Code-Review Overlap

- #7942 (two `*.mutation.sh` batteries run in no gate) names `scripts/test-all.sh`. **Acknowledge:** it is about registering suites, not about reading files. It stays open.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A developer's local run could skip a suite the change breaks; CI's full battery still runs it before merge. The one tree without a required CI check is `apps/web-platform/infra` (#6480); this change can only add an edge there, never remove one.
- **If this leaks, the user's data is exposed via:** no route. The code reads tracked source files and writes only to local caches.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** local test selection is backed by CI, so the worst case is a red CI run instead of a red local run.

## Observability

```yaml
liveness_signal:
  what: "the [affected] MODE line on stderr of each affected run, and the AFFECTED_FALLBACK line on stdout of each degraded one"
  cadence: "per run"
  alert_target: "the agent or developer that started the run; ship's battery-refusal-wait.sh reads the reason"
  configured_in: "scripts/test-all.sh, the block that prints AFFECTED_FALLBACK"
error_reporting:
  destination: "run output only; this is a local tool with no production process, so Sentry does not apply"
  fail_loud: "AFFECTED_FALLBACK reason=extraction-failed status= at= on stdout, one stderr line with the action, and the full battery"
failure_modes:
  - mode: "a tool is killed or cannot read a file during extraction"
    detection: "AFFECTED_FALLBACK reason=extraction-failed status= at= on stdout, and the stderr line with the action"
    alert_route: "the run degrades to the full battery; if a sibling run refuses it, battery-refusal-wait.sh waits, then hands over to CI; through affected-tests.sh the 2400 s budget can end the run as rc 6, and CI is the gate"
  - mode: "the same in receipt mode"
    detection: "ERROR: line with file, status and action in the workflow run log, exit 2"
    alert_route: "scripts/lint-orphan-test-suites.sh turns red in CI"
  - mode: "the last awk of a selection-cache hit dies"
    detection: "SELECTION_CACHE result=miss, the same as an ordinary miss"
    alert_route: "none needed, a fresh selection is printed"
  - mode: "bash older than 4.2"
    detection: "one scratch-session note on stderr"
    alert_route: "the run continues without a private scratch root"
logs:
  where: "the log file of the run"
  retention: "as long as the caller keeps it; CI keeps job logs 90 days"
discoverability_test:
  command: grep -c '_aff_fallback="extraction-failed"' scripts/test-all.sh
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-242 in one new dated section with an `amended_by` entry. No new ADR.

- **Decision 3:** add `extraction-failed` to the list of fallback reasons.
- **Decision 10:** the bounded walk under staged scope covers `runner-changed` only. A broken tool there means the full battery inside the commit hook, or exit 4 when a sibling full run exists. One real case reopens this (F1).
- **Decision 16, a third way to certify,** for a change whose whole effect on selection can be listed beforehand. It holds when: the list is committed before the run and a script checks for exact equality; the list covers edges, probes and reads; every file reached by either side is compared; only gained edges, gained probes or reads, and order changes are listed; the whole stream is compared raw and with each row's edges sorted; both sides read identical tree text, of a commit that is written down, with each side's runner and libs copied outside that tree and `SOLEUR_AFFECTED_DERIVE_CACHE=0` (which turns off both caches); and all of it runs again when the runner or its libs change before merge, through `main` or through a review fix. A lost edge, probe or read, a changed class or a bit going from 1 to 0 still needs the full bench. The section says that it amends the sentence "The full bench stays the contract for a change that is meant to alter selection".
- **Limit 3:** say "today", and give the method. Take every probed path from the derive records. Drop those that start with `:`, `/`, `~` or `../` or hold shell syntax. Filter with `git check-ignore -z --stdin` and read its exit status. Extract the edges of every file that names one, once as it is and once with those paths reported as present. Result then, as stated in #14651 and not measured again here: 506 files, 902 edges against 967, none lost.
- **Limit 4:** closed by this change. In its place state the limits that remain (E8, F3), that an unreadable file now selects everything until it is fixed, and that BSD `sed` or `sort` may refuse invalid UTF-8 (not tested; it would select everything).
- **bash 3.2:** the runner starts and enumerates there. A full run was not shown.

Amend the waitable-class line of ADR-196 with the new reason. ADR-250 (the per-run scratch root) was read: it describes the root on a bash that has `declare -g`, and nothing in it is contradicted. Add one sentence there that below bash 4.2 no root is made.

### C4 views

No C4 change. All three model files were read. Checked against them: no new external person, no external system or vendor, no new container or data store (both caches exist and keep their shape), and no changed access between a person and a surface. The test runner, its derive and its caches are not modelled at any level. `plugins/soleur/test/c4-count-parity.test.sh` passes.

## Guard Contract

### Guard 1 — a broken tool never narrows a selection

**Property.** If any command that feeds the derive fails, the run degrades to the full battery, no selection is stored, and no derive record is stored for the suite being read.

**Assembly.** Every external command inside the derive span and `_affected_classify`: the four feeds (`grep` four times, `sed`, `sort`), the path `sed` and the label `tr`. They all report through one function, `_affected_feed_broken`. Its variable is read in three places: the selection walk, `_affected_emit_receipt`, and since the review `_adc_store`, which stores nothing once it is set and certifies a record from the text in memory, not from the file. Readers of the reason: `_sc_store` and `battery-refusal-wait.sh`; `audit-suite-reads.sh` does not read it (F3). `lint-orphan-test-suites.sh` sees only receipt mode's exit status and `ERROR:` line. The replay side has one more tool, the last `awk` of `_sc_lookup`.

**Threat model.** Accidental: a tool killed for memory, a read error, a full disk, or a later edit that adds a command without a status check. Not covered: someone who removes the check on purpose, another `grep` on `PATH` that gives a wrong answer with status 0, and a command substitution that finds no free file descriptor (bash returns status 0 and no text; a stated limit in ADR-242).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the `\|\| _affected_feed_broken` arm of feed 1 | RED: `grep` killed in feed 1, real runner |
| 2 | Drop the arm of feed 4 only | RED: `sort` killed, real runner |
| 3 | Drop the arm of feed 2, of feed 3, of the path `sed`, of the label `tr` (four mutations) | RED: one row each in the derive suite |
| 4 | `_affected_feed_rc` checks only the last status | RED: `grep` killed in front of a healthy `sed` |
| 5 | Treat status 2 as "no match" | RED: a stand-in `grep` that exits 2 for the feed (an unreadable file proves nothing for root in a container) |
| 6 | Remove the check after the classify call in the walk | RED: no `AFFECTED_FALLBACK` line |
| 7 | Remove the test of the mark in `_adc_store` (the `unrecordable` element was dropped by ruling F4-r) | RED: derive-cache suite T27, a healthy suite and then two that read the broken file, in one process |
| 8 | Add, rename or drop a reason in the runner only | RED: a table of reason and expected class in the refusal-wait suite no longer equals the `_aff_fallback="…"` literals of the runner (six with this change) |
| 9 | Add a fifth feed without an arm, or put back a `< <(` or a `<<<` | RED: census row |
| 10 | Serve a cache hit without reading the last `awk`'s status | RED: that `awk` prints one row and dies |
| 11 | Remove the check in `_affected_emit_receipt` | RED: derive suite, exit 2 and `ERROR:` with the file name, no `AFFECTED_CLASS` line |
| 12 | Remove the helper test at the start of `_affected_emit_receipt` | RED: the same harness with `_affected_split` unset |
| 13 | Drop `_affected_split` from the `unset -f` line, or from the `_AFF_LIB_OK` test (two mutations) | RED: a lib with only `_affected_glob_split` and an exported function of the other name must give index flag 0 |
| 14 | Do not skip the zero-selected refusal | RED: mini repository with `foo-edge` first in the stream; it would exit 4 with `zero-selected` |
| 15 | `_affected_feed_rc` returns the first bad status | RED: `sed` exits 1 while `grep` still has much to write; expect status 1 and the second text |
| 16 | Print the staged line always, or never (two mutations) | RED: the line is there under `--affected-scope=staged` and absent under `branch` |
| 17 | Put `AFFECTED_FALLBACK` into the stderr line | RED: the runner's own output (stdout and stderr) of a killed-tool run plus the sibling refusal must classify as `contention` |

Rows 1 to 3 run each mutation twice: the arm dropped, and the arm replaced by `|| true`. The first ends the shell with 137; the second is the silent fault this guard exists for. The derive suite's snippets set `set -euo pipefail` themselves, because `derive_run` does not. For row 11 the suite also extracts `_affected_emit_receipt` and sets `_PRINT_AFFECTED=1` and `TEST_GROUP=all`; its fixture suite must have no edge except itself, because print mode stops at the first edge.

Two more rows show exit 4 for the new reason, with `SOLEUR_SUBAGENT=1` and with a sibling, in `plugins/soleur/test/fanout-suite-scope.test.sh` after arm 11g. They check exit 4, the reason line and the refusal text, not `ARM_SUITES`: the nested enumeration writes to the same record file.

The census row reads the span and `_affected_classify`, lists every `$(`, backtick, `<(`, `<<<` and pipe outside comments, and compares them with a reviewed list written in the row. Anything it finds that is not on that list fails. B19 reports the substitutions, pipes, here-strings and input redirects it finds, and the commands it names; it finds a forgotten check and proves nothing. Not seen, for example: a command held in a variable, in quotes or right behind a `)`, a tool outside its list, a helper defined outside the block, a second command inside a reviewed substitution, and a pipe that reads like a `case` pattern (ruling TD-2). Each listed command must have a broken-mark arm, and from commit 2 on each `grep` that reads a file must have `-a`.

**Harness rows.** Removing the stand-in from `PATH` must turn the killed-tool rows red: each checks a log the stand-in writes outside the runner. Must pass: a file with no match in any feed (statuses 1, 0) keeps the normal selection and stores a record; a file name with a space; a run with the cache switched off.

**Anchor.** The rows compare against a fixture whose edges are written out by hand, not against the runner's own healthy output.

The killed-tool rows for `grep`, `sed` and `sort` run the real runner with its own `set -euo pipefail`, in the mini repository of `scripts/lib/test-selection-cache.test.sh`. The stand-in is a script on `PATH` that kills itself on the first call whose arguments are those of the target feed, logs that call, and passes every other call to the real tool. A `grep` stand-in that dies on its very first call would be spent in the bare-repository check at the top of the runner. Each row checks: the reason line, `AFFECTED_SUMMARY selected=all … fallback=extraction-failed` with no `AFFECTED_SELECTED` row, exit 0 under `--print-selection`, `stored=0 reason=not-ready` and no record for the suite that broke, then a normal selection with `stored=1` in the next run. Without the two `stored=` lines a missing file could just mean a dirty tree. Records of suites classified earlier in the run are complete and are expected.

### Guard 2 — a NUL byte hides nothing and admits nothing

**Property.** A file's edges are the same with and without a NUL byte in it, and only identifiers enter the variable map.

**Assembly.** The four feed `grep` calls, and the one place that reads a name on the fast path. There is no other reader of file content in the span.

**Threat model.** Accidental: a file that gains a NUL byte, or a fifth feed added without `-a`. Accepted: bash 5 drops the NUL and keeps the rest of the line, so a name split by one is joined.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `-a` from feed 1 | RED: `load '<file>'` and `import … from '<file>'` lines in a NUL file (feed 3 also reads a `source` line, so that would stay green) |
| 2 | Remove `-a` from feed 2 | RED: `VAR=` line in a NUL file |
| 3 | Remove `-a` from feed 3 | RED: `bash <file>` line in a NUL file |
| 4 | Remove `-a` from feed 4 | RED: `$VAR/path` in a NUL file on a line without an invocation word, for example `cat "$D/x.sh"` |
| 5 | Remove the name check | RED: a name part with a control byte enters the map |
| 6 | Name check accepts a leading digit | RED: `1A="x"` enters the map |
| 7 | Strip only blanks from the `cd` target | RED: the unquoted `cd lib 2>/dev/null` spelling (the quoted one works today) |

Rows 5 and 6 share one fixture and use a stand-in `grep` for feed 2 that prints every line and logs that it ran, because the real `grep` lets no such line through. They read the map through the `asg_map` injection of rows P1 and P2, since it is a local variable.

**Harness rows.** Emptying the NUL fixture must fail the rows: each first checks that the file does hold a NUL byte. Must pass: the same file without the NUL byte gives the same edges; a quoted `cd` target is unchanged.

**Anchor.** Expected edges are written out in the row.

### Guard 3 — "is this path in the diff" cannot fail quietly

**Property.** A path that is in the diff is reported as touched, even when no temp file can be made.

**Assembly.** `_diff_edge_hit` (both `glob:` arms and the plain arms) and the two runner-in-the-diff tests. `_infra_trigger_hit` asks the same question; it was a stated limit (E8) and is fixed since ruling E8-r (2026-12-28).

**Threat model.** Accidental: a full disk, a file-size limit, a killed `grep`. Not covered: the git commands that build the list, which get their own issue.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Put the here-string back in the `dir` arm | RED: 4,000-line diff with file size limit 0 |
| 2 | Put it back in the `root` arm only | RED: the same row for a root pattern |
| 3 | The runner test checks only the first of the two paths | RED: the existing `_fb_lits` row |
| 4 | Split helper leaves `set -f` on | RED: `$-` differs before and after, checked with `f` off and with `f` on beforehand |
| 5 | Split helper runs without `set -f` | RED: a line `*` becomes file names |
| 6 | The fail-wide test asks only for `_affected_glob_split` | RED: a lib without the split helper must match |

Rows 1, 2 and 6 live in `scripts/test-affected-derive.test.sh`. They extract the function as `scripts/pre-push-ratchet-lane.test.sh` does and set `_NL`, `_diff_names` and `_DEH_SRC`.

**Harness rows.** The no-temp row runs in its own subshell: build the diff text, then `trap '' XFSZ`, then `ulimit -f 0`; it reports through a pipe, never a file. Without the trap the here-string ends the shell with status 153 and the row could report nothing. It first proves that a here-string of that size fails there; if it does not, the row fails and does not skip. Must pass: a path that is not in the diff is still "not touched" with no temp space.

**Anchor.** The list of runner paths is compared with `CLOSURE_LEAF_FILES`, which lives in another file.

### Guard 4 — the scratch allocator refuses cleanly on an old bash

**Property.** On a bash that lacks what the allocator needs, it returns non-zero with one note and never ends the caller.

**Assembly.** `soleur_scratch_session_begin`, the only function that uses the three constructs, and its first lines, which every caller passes.

**Threat model.** Accidental: a developer on macOS with bash 3.2. Not covered: a full run on that bash.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `$BASHPID` without the default | RED: `unset BASHPID` row under `set -u`: the caller prints a marker after the call, and the row needs the marker and status 1 |
| 2 | Move the version check below the subshell check | RED: the old-bash row, which also unsets `BASHPID`, expects the version note |
| 3 | Version check compares only the major number | RED: a pretended 4.1 must refuse, 4.2 must pass |
| 4 | Use `${BASHPID:-$$}` | RED: the same row, called in a subshell, must see status 1 |

**Harness rows.** The version rows run a copy of the lib with the version test's input replaced; the row fails if that text is not found exactly once. Must pass: a normal bash 5 call still allocates a root.

**Anchor.** None stored.

## Verification

1. **Rows first.** Each new row is seen failing on the code before its fix, and the failure is noted in `measurements.md`.
2. **Suites to run locally,** one or two at a time in the capped scope (last measured time):
   `scripts/test-affected-derive.test.sh` (4 s), `scripts/test-affected-derive-cache.test.sh` (1 s), `scripts/lib/test-selection-cache.test.sh` (2 s), `tests/scripts/test-scratch-session.sh` (17 s; both of its floors move), `plugins/soleur/test/ship-battery-refusal-wait.test.sh` (51 s), and the two suites whose text anchor changes. Everything else, including the heavy `scripts/test-all-affected-*` arms, is left to CI's required `test` check on the pushed head.
3. **bash 3.2.57:** the two derive suites and the new selection-cache rows in the container image used for #13221.
4. **Identity comparison,** once for commit 1 against the merge-base (nothing may differ) and once for commit 2 against commit 1 (only the declared list may differ):
   - Per file, also with the cache off: edges in order, and the sorted probe and read lists, for every file that either side reaches (about 2,070). Split in two halves that run together; about 3 minutes.
   - Whole stream: one `--print-selection` pass per side in two worktrees of one commit, with each side's runner and libs copied outside them, over the probe list that declines nothing (all 923 registrations). `measurements.md` names the commit whose tree is read. About 4 minutes with both sides together. Both sides run with `SOLEUR_AFFECTED_DERIVE_CACHE=0`: the cache key names the worktree's code, not the runner that is executing, so a reused worktree would replay the other side's records. Commit 1 is compared raw with `affected-prepass-bench.sh --compare-only`. Commit 2 is compared with `check-declared.sh`, raw and with each row's edges sorted.
   - **These come last.** Any later change to `scripts/test-all.sh` or one of its libs, review fixes included, voids the result: the final head is then compared with the merge-base against the declared list.
   - These run longer than a minute because a sample cannot show that nothing else changed.
5. **The reach of the NUL files** is read again from the final stream over all registrations. It must still be the four suites named above; a fifth must be explained.
6. **Real run with a killed tool:** `--print-selection --paths=README.md` in a throwaway worktree with the stand-in `grep` aimed at feed 1. Expect `reason=extraction-failed` with status 137 and the file, no `.sel` file and no record for the suite that broke.

## Acceptance Criteria

### Pre-merge

Evidence: the rows and comparisons in `measurements.md`, and the commands of AC6, AC12 to AC14, AC16 and AC17 run on `2382098907`. The whole suites run in CI (AC15).

- [x] AC1: with a `grep`, `sed` or `sort` that kills itself once inside a feed, the real runner prints `AFFECTED_FALLBACK` with `reason=extraction-failed`, the status and the file, and `selected=all`, stores no selection, and stores no derive record for that suite. The next run selects normally. The stderr action differs for a signal and for any other status, as in the table of Phase 2 step 7.
- [x] AC2: a file with a NUL byte gives the same edges as the same file without it, for each of the four feeds.
- [x] AC3: a line whose name part is not an identifier does not enter the variable map (shown with a stand-in, because `grep` stops such lines first).
- [x] AC4: `R="$(cd lib && pwd)"` and `R="$(cd lib 2>/dev/null && pwd)"` both lead to `lib/x.sh`.
- [x] AC5: a changed path is reported as touched when no temp file can be made, for both `glob:` forms.
- [x] AC6: the derive span and `_affected_classify` hold no `< <(` and no `<<<`, and every external command there has a broken-mark arm (census row).
- [x] AC7: `battery-refusal-wait.sh --classify-only` answers `class=contention` for a log made of the runner's own output from a killed-tool run plus the sibling refusal, and still `class=not-waitable` for an unknown reason.
- [x] AC8: in receipt mode a broken feed exits non-zero with an `ERROR:` line on stdout that names the file or label, the status and the action, and so does a missing split helper.
- [x] AC9: `soleur_scratch_session_begin` returns non-zero with one note when `BASHPID` is unset or bash is older than 4.2, and the runner still enumerates on 3.2.57.
- [x] AC10: on the code that ships, commit 1 against the merge-base shows no difference; commit 2 against commit 1 shows exactly the declared list, and `declared-differences.tsv` was committed before the first run. Both results are in `measurements.md`.
- [x] AC11: over all registrations the NUL files are reached by exactly the four suites named in Research Insights, or each extra suite is explained in `measurements.md`.
- [x] AC12: ADR-242 has the amendment and the `amended_by` entry; ADR-196's line names the new reason; ADR-250 has its sentence.
- [x] AC13: the five text corrections and the T23 comment are in. In the six corrected files `grep` finds none of `75 tracked files`, `five prefilters had no row`, `stops at the first path that starts with`, `each with a mutation`, or the old live paths of the #13221 plan and spec directory.
- [x] AC14: `git diff --name-only origin/main...HEAD` lists nothing under `apps/web-platform/infra/`, no `scripts/suite-durations*.tsv`, no `scripts/suite-shard-legs.tsv` and no `scripts/lib/test-affected-paths.sh`.
- [ ] AC15: CI's required `test` check is green on the final head. Review-Evidence is posted in the machine format.
- [x] AC16: the pull request body says `Closes #14651` and closes no other issue. The follow-up issue from E8 and F3 exists and is linked.
- [x] AC17: `scripts/lint-skill-body-budget.py` passes and `work/SKILL.md` has at least 50 bytes free.
- [x] AC18: when the last `awk` of a selection-cache hit dies, the lookup is a miss, a fresh selection is printed and no partial row appears.

### Post-merge

No manual step, no Terraform and no secret. The merge does start the usual plugin release, docs deploy and web-platform release, because files under `plugins/soleur/skills/` change. Check that those runs finish.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "loses edges when a file holds a NUL byte" | Phase 3 step 1, Guard 2 | mapped |
| 2 | "or when a grep/sed/sort stage is killed" | Phase 2 steps 1 to 4, 7, Guard 1 | mapped |
| 3 | "Scope is the issue body (items 1 to 6, item 4 is required by ruling D32)" | item 1: Phase 3 step 1; item 2: Phase 2 step 6; item 3: Phase 3 step 2; item 4: Phase 2 steps 2 to 7; item 5: Phase 2 step 12; item 6: Phase 4 steps 1 and 2 | mapped |
| 4 | "plus the five text corrections in the first issue comment" | Phase 4 step 3 | mapped |
| 5 | "it needs the identity comparison of ADR-242 decision 16 with every difference explained" | Phase 1, Verification 4 | mapped |
| 6 | "the reach of the NUL/invalid-UTF-8 files rechecked over all registrations" | Verification 5 | mapped |
| 7 | "One PR that closes this issue only" | AC16 | mapped |
| 8 | "re-verify each at the stated commit before planning to write it" | Research Insights, correction table | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 2 steps 1 to 4, 6, 7, 12 | "Scope is the issue body (items 1 to 6" | asked |
| Phase 2 steps 5, 9, 10 and 13 | — | inferred — justification: rulings E3, E7 and F2; the same fault by another route, and leaving it would make "a broken tool selects everything" false |
| Phase 2 steps 8 and 11 | — | inferred — justification: a new reason that its readers do not know is treated as a hard stop, and a wrong receipt would be read as a class |
| Phase 1 | "with every difference explained" | asked |
| Phase 4 step 4 | — | inferred — justification: ruling E8 leaves a known gap out, and an untracked gap is lost |

### Split Assessment

- Subsystems touched: 4 — `scripts`, `plugins/soleur`, `tests/scripts`, `knowledge-base`
- Planned files: 26 | Estimated changed lines: 950
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. All three thresholds are met. Still one, because the user asked for "One PR that closes this issue only", three of the four roots carry only tests, docs or a one-word list entry, and the parts share one proof: two pull requests would run the comparison twice. Most of the growth is test rows.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on fourteen questions (E1 to E8, F1 to F4, G1 and G2 in `decision-challenges.md`). It corrected three planned choices: the here-string became an array split, the `cd` fix also strips a redirect, and the default for a missing `BASHPID` became empty. It added the `_diff_edge_hit` fix and dissented on nothing that blocks.

No user interface, no legal, product, marketing, sales, finance, operations or support effect.

## Risks

- **The commit hook.** It runs with staged scope. A tool killed there now means the full battery inside `git commit`, or a refused commit (exit 4) when a sibling full run exists. The extra line says whether to commit again or to fix a file first. Accepted in rulings F1 and G1.
- **More full runs.** An unreadable tracked file, or a `grep` without `-a`, now degrades every run to the full battery. That is the safe direction, and the message names the file.
- **Editing `scripts/lib/affected-glob.sh` and `scripts/test-all.sh` empties every derive cache once** and makes local affected runs of this branch fall back to the full battery (`runner-changed`). CI covers it.
- **A capture in `$(...)` can end a `set -e` script in silence.** Each one has an `||` arm, and the killed-tool rows run with `-e` on.
- **`main` moves.** #14826 and #14800 change registrations and edges. If either merges first, merge `main` and run both comparisons again.
- **If this branch leaves the merge queue,** check whether it merged or failed before saying anything about progress.

### Precedents for the shell patterns

| Pattern | Precedent in the repository | Difference here |
|---|---|---|
| Read `PIPESTATUS` right after the pipeline | `scripts/audit-suite-reads.sh` (`arch_rc=("${PIPESTATUS[@]}")`), `scripts/lib/bastion-boot-verify.sh` (inside a `$(...)`) | Passed to a helper that knows status 1 from the first stage is normal |
| `set -f` around an unquoted split | `.claude/hooks/lib/commit-target-roots.sh`, `.claude/hooks/lib/hook-input.sh` | Puts back the state it found, because `$-` is part of the selection-cache key |
| Results in globals, not stdout | `_affected_glob_split` in the same lib | None |
| Cleaning a name before printing it | `_aff_runner_banner` | None |

## Alternatives Considered

| Alternative | Why not |
|---|---|
| Set `SOLEUR_AFFECTED_DERIVE_CACHE=0` by default | Stops the storing but not the narrow run, and makes every pass cost about 210 CPU-seconds |
| `pipefail` alone | Does not reach a process substitution; its status is never read |
| Retry a killed tool once | D32 rules it out, and it hides a machine short of memory |
| Skip the certification and rely on CI | CI runs every suite, so it cannot see a lost edge |
