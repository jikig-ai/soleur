---
title: "fix: skip --rows-split suites in pre-push ratchet lane and add timeout -k 10"
type: fix
date: 2026-12-10
slug: fix-ratchet-lane-skip-rows-split-and-timeout-kill
branch: feat-one-shot-ratchet-lane-skip-rows-split-k10
pr: 13930
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix: skip --rows-split suites in pre-push ratchet lane and add timeout -k 10

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Overview, Research Insights, Implementation Details, Guard Contract, Acceptance Criteria, Test Scenarios
**Verification passes run:** Live `--enumerate-commands` empirical probe (with and without `SOLEUR_TEST_FORCE_ALL=1`), live GNU `timeout -k` exit-code probe, precedent-diff check across repo `timeout -k` callers, open code-review overlap check, AGENTS.md rule-ID verification, ADR-242 alignment check, `lint-guard-contract.py` + `lint-infra-no-human-steps.py` validation.

### Key Improvements

1. **Caught `--pr-gated` enumeration blind spot (`SOLEUR_TEST_FORCE_ALL=1` on enumerate probe only):** Empirical probing of `bash scripts/test-all.sh --enumerate-commands scripts` on a clean branch showed `cmd=821 decl=15` (all 6 `--rows` arms emitted as `SUITE_COMMAND_DECLINED`) and `scripts-heavy` `cmd=0 decl=3`. Passing `SOLEUR_TEST_FORCE_ALL=1` solely on the `--enumerate-commands` probe (never in `LANE_ENV`) turns all 5 groups to `decl=0` (`scripts` `cmd=836`, `scripts-heavy` `cmd=3`) without changing positional args (`$1 == --enumerate-commands`, `$2 == $_grp`), preserving 100% compatibility with existing stub tests while guaranteeing `--rows` and `scripts-heavy` registrations always emit `SUITE_COMMAND`.
2. **Label-safe, trailing-flag-safe `\t--rows\t` parsing + `*/lib/*` symmetry:** Stripping `SUITE_COMMAND<TAB><label>` before testing `$'\t'"$_eargv" == *$'\t--rows\t'*` prevents false skips from a label named `--rows`, a trailing boolean `--rows` flag with no range argument (such as `scripts/measure-plan-sharp-edges-turns.sh --rows`), a path substring containing `--rows`, or `SUITE_COMMAND_DECLINED` rows. Checking `ROWS_SPLIT_FILES` in both the `*/lib/*` branch and the regular suite branch ensures registered `--rows`-split lib suites also emit `reason=rows-split`.
3. **Zero-bloat, mutation-verified `-k 10` testing:** Verified `timeout (GNU coreutils) 9.12` escalates a SIGTERM-ignoring child to exit `137` (already mapped to `TIMEOUT` at `scripts/pre-push-ratchet-lane.sh:598` and `:730`). Designed a fast `<1s` `PATH`-prepended `timeout` shim test + mutant splice + `rc=137` scoring arm instead of an 11-second real sleep, keeping `scripts/pre-push-ratchet-lane.test.sh` near its 10.8s measured duration (`scripts/suite-durations.tsv:645`).

### New Considerations Discovered

- `scripts/pre-push-ratchet-lane.test.sh` Arm 21(b) extracts the group list via `grep -oE 'for _grp in [^;]+; do'` — the loop header `for _grp in scripts bun webplat infra scripts-heavy; do` MUST stay verbatim.
- `scripts/pre-push-ratchet-lane.test.sh` Arm 4(l) and `fixture-relative-assert.test.sh` require single-source `cp` destinations (never multi-source `cp a b "$dir/"`), `assert_fixture_dir` guards before fixture writes, file-operand `grep` (never `producer | grep -q` under `set -o pipefail`), and lockstep increments to `MIN_ASSERTED` (currently `114`).
- `scripts/test-affected-kb-consumers.baseline.txt` pins `scripts/pre-push-ratchet-lane` to `knowledge-base`, `knowledge-base/legal`, and `knowledge-base/project`; new test arms must not introduce new `knowledge-base/<other>` literals.

## Overview

Fix two reliability gaps in `scripts/pre-push-ratchet-lane.sh`:

1. **Skip `--rows`-split suites in the branch-touched tier:** Suites split across `--rows A-B` arms in `scripts/test-all.sh` (currently `scripts/lint-orphan-test-suites.test.sh` at ~10 min across 2 arms and `scripts/test-all-affected.test.sh` at ~29 min across 4 arms) live in the `scripts` TEST_GROUP rather than `scripts-heavy`. When a branch touches one of these files, the branch-touched tier runs `bash -- "$bf"` unsplit (all rows), deterministically hitting `MEMBER_TIMEOUT` (300s) and false-RED blocking pushes and `gh pr ready`. Detect `--rows`-split `scripts` registrations via `scripts/test-all.sh --enumerate-commands scripts` carrying `\t--rows\t` in argv and skip them with `reason=rows-split` (matching the existing `scripts-heavy` skip rationale, and failing toward coverage if enumeration degrades).
2. **Add `-k 10` to `timeout` in `run_bounded()`:** Pass `-k 10` (`"$TO_BIN" -k 10 "$_secs" "$@"`) so a timed-out command or grandchild that traps/ignores `SIGTERM` is forcefully killed with `SIGKILL` 10 seconds after expiry rather than hanging `run_bounded()` indefinitely.

## Problem Statement / Motivation

- **Why `--rows`-split suites false-RED the pre-push lane:** `scripts/pre-push-ratchet-lane.sh:615-623` already documents skipping `scripts-heavy` members because they exceed `MEMBER_TIMEOUT` (300s) and block pushes for a non-defect. However, `--rows`-split batteries are placed in the `scripts` TEST_GROUP so CI distributes their `--rows A-B` arms across `test-scripts` shard legs (`scripts/test-all.sh:6236-6237`, `7854-7857`). Because the branch-touched tier dispatches touched files bare (`bash -- "$bf"` at line 725), any branch editing a `--rows`-split battery runs the full unsplit battery (~10–29 min) under a 300s cap and always times out.
- **Why `run_bounded()` needs `-k 10`:** Currently `scripts/pre-push-ratchet-lane.sh:247` invokes `"$TO_BIN" "$_secs" "$@"`. Without `-k 10`, a child process that traps or ignores `SIGTERM` (or leaves a subshell/pipeline open on `SIGTERM`) never terminates after `$_secs`, defeating both per-member bounds and the fetch/worktree/merge/enumerate bounds. Repo-wide sibling wrappers (`plugins/soleur/scripts/lib/affected-tests/common.sh:154-158`, `plugins/soleur/scripts/resolve-regenerable-conflicts.sh:294-295`) already use `timeout -k 10` / `gtimeout -k 10`.

## Research Insights

### Premise Validation

- **PR #13930:** Verified live via `gh pr view 13930` — state `OPEN`, `isDraft: true`, `headRefName: feat-one-shot-ratchet-lane-skip-rows-split-k10`, `baseRefName: main`.
- **Source files on `origin/main`:** Verified `scripts/pre-push-ratchet-lane.sh` (759 lines; `run_bounded` at lines 242–252 lacks `-k 10`; `--enumerate-commands` loop at lines 639–671 only separates `SCRIPTS_FILES` vs `NONSCRIPTS_FILES` and does not inspect `--rows`), `scripts/pre-push-ratchet-lane.test.sh` (1667 lines; `MIN_ASSERTED=114`), `scripts/test-all.sh` (`_shard_enumerate_command_emit` at lines 1768–1790 emits `SUITE_COMMAND\t<label>\t<argv0>\t...`), and `scripts/lib/rows-range.sh` (enforces two-token `--rows A-B` form only; rejects `--rows=A-B`).
- **ADR corpus:** Checked `knowledge-base/engineering/architecture/decisions/` — ADR-242 (`Amendment — 2026-10-01 (#9400)` and `decision 5`) describes `scripts/pre-push-ratchet-lane.sh` as a cheap local net in front of CI (ADR-183 required `test` remains the merge gate) and specifies that `--enumerate*` answers "what is registered". Skipping `--rows`-split batteries in the branch-touched tier aligns with ADR-242 and `scripts-heavy` skipping; CI still runs every `--rows` arm.
- **AGENTS.md rule IDs verified active:** `hr-weigh-every-decision-against-target-user-impact`, `hr-observability-as-plan-quality-gate`, `cq-test-fixtures-synthesized-only`.

### Mechanism Minimality (Property List & Cut List)

**Property List:**
1. When a branch diff touches a suite registered under `scripts` with `\t--rows\t` in its `SUITE_COMMAND` argv, `scripts/pre-push-ratchet-lane.sh`'s branch-touched tier skips it with a named receipt (`verdict=SKIP`, `reason=rows-split`) instead of running it bare to timeout.
2. When a branch diff touches an unsplit `scripts` suite (including one with a trailing boolean `--rows` flag, a label named `--rows`, or only a `SUITE_COMMAND_DECLINED` row), or when `--enumerate-commands` fails (`MEMBERSHIP_OK=0`), the branch-touched tier still dispatches it.
3. Every `run_bounded()` invocation passes `-k 10` to GNU `timeout` / Homebrew `gtimeout` so SIGTERM-ignoring children receive SIGKILL after a 10s grace window and exit `137` (scored `TIMEOUT` -> lane `RED`).

**Cut List:**
- No `PREPUSH_LANE_KILL_GRACE` env knob — `-k 10` is fixed per ask and repo precedent (`common.sh:154`); testing `-k 10` uses a `PATH`-prepended `timeout` shim instead of adding a production env seam.
- No hardcoded `--rows` suite allowlist — detection reads the runner's live `--enumerate-commands scripts` stream, so future `--rows`-split suites are skipped automatically without drift pins.
- No change to `LANE_ENV` — `SOLEUR_TEST_FORCE_ALL=1` is scoped exclusively to the `--enumerate-commands` invocation so dispatched suites never inherit it.

### Empirical Probe Evidence

Measured in the worktree (`scripts/test-all.sh`):

```text
Group          plain (env -i)            SOLEUR_TEST_FORCE_ALL=1
scripts        cmd=821  decl=15          cmd=836  decl=0
bun            cmd=8    decl=0           cmd=8    decl=0
webplat        cmd=9    decl=1           cmd=10   decl=0
infra          cmd=1    decl=0           cmd=1    decl=0
scripts-heavy  cmd=0    decl=3           cmd=3    decl=0
```

Live `--rows` records emitted by `SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands scripts`:

```text
SUITE_COMMAND	scripts/lint-orphan-test-suites-mutations-a	bash	scripts/lint-orphan-test-suites.test.sh	--rows	1-18
SUITE_COMMAND	scripts/lint-orphan-test-suites-mutations-b	bash	scripts/lint-orphan-test-suites.test.sh	--rows	19-40
SUITE_COMMAND	scripts/test-all-affected-a	bash	scripts/test-all-affected.test.sh	--rows	1-13
SUITE_COMMAND	scripts/test-all-affected-b	bash	scripts/test-all-affected.test.sh	--rows	14-32
SUITE_COMMAND	scripts/test-all-affected-c	bash	scripts/test-all-affected.test.sh	--rows	33-36
SUITE_COMMAND	scripts/test-all-affected-d	bash	scripts/test-all-affected.test.sh	--rows	37-38
```

Live `timeout -k` probe on host (`timeout (GNU coreutils) 9.12`):

```text
$ timeout -k 1 1 bash -c 'trap "" TERM; sleep 5'; echo "rc=$?"
rc=137
```

### Precedent-Diff Gate (Pattern-Bound Behavior: `timeout -k 10`)

| File | Current Pattern | Plan Pattern (`scripts/pre-push-ratchet-lane.sh`) |
|---|---|---|
| `plugins/soleur/scripts/lib/affected-tests/common.sh:153-159` | `timeout -k 10 "$secs" "$@"` / `gtimeout -k 10 "$secs" "$@"` | `"$TO_BIN" -k 10 "$_secs" "$@"` (where `TO_BIN` resolves `timeout` then `gtimeout`, bare fallback when absent) |
| `plugins/soleur/scripts/resolve-regenerable-conflicts.sh:294-295` | `_to=(timeout -k 10 "$REGEN_TIMEOUT_S")` / `gtimeout -k 10` | Identical `-k 10` grace duration and flag ordering (`-k 10 "$_secs"`) |
| `scripts/pre-push-ratchet-lane.sh:598,730` | `124\|137) mv=TIMEOUT ;;` | Already maps both `124` (SIGTERM) and `137` (`-k 10` SIGKILL) to `mv=TIMEOUT` |

## Open Code-Review Overlap

Checked live via `gh issue list --label code-review --state open --limit 200` filtered for `pre-push-ratchet-lane.sh` and `pre-push-ratchet-lane.test.sh`:

None.

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh` — add `-k 10` to `run_bounded()`, pass `SOLEUR_TEST_FORCE_ALL=1` to `--enumerate-commands` probes, collect `--rows`-split `scripts` suite paths into `ROWS_SPLIT_FILES`, and skip them in the branch-touched tier with `reason=rows-split` (both regular and `*/lib/*` paths) when `MEMBERSHIP_OK == 1`.
- `scripts/pre-push-ratchet-lane.test.sh` — add Arm 13(vii) covering `--rows`-split skipping (regular + `*/lib/*` + non-matching controls + `SOLEUR_TEST_FORCE_ALL=1` probe scoping + degraded-enumerate fail-to-coverage + live `test-all.sh` producer parity), add Arm 15(b) covering `-k 10` argv contract via `timeout` shim + mutant splice + `rc=137` `TIMEOUT` scoring, and bump `MIN_ASSERTED` in lockstep.

## Implementation Details

### 1. `run_bounded()` in `scripts/pre-push-ratchet-lane.sh:242-252`

Update `run_bounded()` to pass `-k 10` to `$TO_BIN`:

```bash
# run_bounded <secs> <cmd...> — run under the timeout binary when one exists.
# `-k 10` escalates to SIGKILL 10s after SIGTERM expiry so a TERM-ignoring child
# or open grandchild cannot hang the lane (both GNU timeout and BSD/Homebrew
# gtimeout support `-k`; rc 137 is already scored as TIMEOUT at dispatch).
run_bounded() {
  local _secs="$1"; shift
  local _rc=0
  if [[ -n "$TO_BIN" ]]; then
    "$TO_BIN" -k 10 "$_secs" "$@" || _rc=$?
  else
    "$@" || _rc=$?
  fi
  return "$_rc"
}
```

### 2. `--rows`-split detection and skipping in `scripts/pre-push-ratchet-lane.sh:360,615-715`

- **Line 360 comment update:** Clarify that `LANE_ENV` scrubs ambient `SOLEUR_TEST_FORCE_ALL` so member executions never inherit it, while the `--enumerate-commands` probe explicitly sets `SOLEUR_TEST_FORCE_ALL=1` so `--pr-gated` registrations emit `SUITE_COMMAND` rather than `SUITE_COMMAND_DECLINED`.
- **Enumerate probe (lines 639–671):**
  - Keep `for _grp in scripts bun webplat infra scripts-heavy; do` **verbatim** (pinned by `scripts/pre-push-ratchet-lane.test.sh` Arm 21b).
  - Declare `ROWS_SPLIT_FILES=()` alongside `NONSCRIPTS_FILES=()` and `SCRIPTS_FILES=()`.
  - Invoke enumerate with `SOLEUR_TEST_FORCE_ALL=1` inline on the probe command only:
    ```bash
    if ! _enum="$(cd "$SCRATCH" && run_bounded 90 \
        "${LANE_ENV[@]}" SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands "$_grp" 2>/dev/null)"; then
    ```
  - Inside the `while IFS= read -r _eline` loop:
    ```bash
    [[ "$_eline" == "SUITE_COMMAND"$'\t'* ]] || continue
    _erest="${_eline#SUITE_COMMAND$'\t'}"
    _is_rows_split=0
    if [[ "$_grp" == "scripts" && "$_erest" == *$'\t'* ]]; then
      _eargv="${_erest#*$'\t'}"
      [[ $'\t'"$_eargv" == *$'\t--rows\t'* ]] && _is_rows_split=1
    fi
    for tok in $_eline; do
      case "$tok" in
        */*.test.sh|*/test_*.sh|*/test-*.sh)
          case "$_grp" in
            scripts)
              if (( _is_rows_split == 1 )); then
                ROWS_SPLIT_FILES["$tok"]=1
              else
                SCRIPTS_FILES["$tok"]=1
              fi
              ;;
            *) NONSCRIPTS_FILES["$tok"]=1 ;;
          esac
          ;;
      esac
    done
    ```
- **Branch-touched dispatch loop (lines 685–715):**
  - In the `*/lib/*` branch (lines 685–693), check `ROWS_SPLIT_FILES[$bf]` BEFORE `SCRIPTS_FILES[$bf]`:
    ```bash
    if [[ "$MEMBERSHIP_OK" == 1 && "$bf" == */lib/* ]]; then
      if [[ -n "${ROWS_SPLIT_FILES[$bf]:-}" ]]; then
        member_line "$_bname0" "branch" SKIP 0 "reason=rows-split"; continue
      elif [[ -n "${SCRIPTS_FILES[$bf]:-}" ]]; then
        : # registered lib suite — dispatch below like any other suite
      elif [[ -n "${NONSCRIPTS_FILES[$bf]:-}" ]]; then
        member_line "$_bname0" "branch" SKIP 0 "reason=needs-deps"; continue
      else
        member_line "$_bname0" "branch" SKIP 0 "reason=lib-not-registered"; continue
      fi
    ```
  - In the regular suite branch (after `MEMBER_FILES` and `NONSCRIPTS_FILES` checks, lines 707–711):
    ```bash
    if [[ "$MEMBERSHIP_OK" == 1 && -n "${ROWS_SPLIT_FILES[$bf]:-}" ]]; then
      member_line "$bname" "branch" SKIP 0 "reason=rows-split"
      continue
    fi
    ```
  - Update the header comment above lines 615–623 to note that `--rows`-split `scripts` batteries are skipped with `reason=rows-split` for the same timeout rationale as `scripts-heavy`.

### 3. Tests in `scripts/pre-push-ratchet-lane.test.sh`

- **Arm 13(vii) — `--rows`-split skip, non-matching controls, env isolation, degraded fallback, and live runner parity:**
  1. Synthesized fixture (`new_fixture a13g`) with stub `scripts/test-all.sh` that:
     - Only emits the `--rows` rows under `scripts` when `[[ "${SOLEUR_TEST_FORCE_ALL:-}" == "1" ]]` (proving the probe passes `SOLEUR_TEST_FORCE_ALL=1`).
     - Emits:
       - `SUITE_COMMAND\tscripts/rowsleaf-a\tbash\tscripts/test-rowsleaf.sh\t--rows\t1-5`
       - `SUITE_COMMAND\tscripts/rowsleaf-b\tbash\tscripts/test-rowsleaf.sh\t--rows\t6-10`
       - `SUITE_COMMAND\tscripts/lib-rowsleaf-a\tbash\tscripts/lib/test-librows.sh\t--rows\t1-4`
       - `SUITE_COMMAND\tscripts/boolrows\tbash\tscripts/test-boolrows.sh\t--rows` (trailing `--rows` without arg)
       - `SUITE_COMMAND\t--rows\tbash\tscripts/test-labelrows.sh` (label literally `--rows`)
       - `SUITE_COMMAND_DECLINED\tscripts/declrows-a\tbash scripts/test-declrows.sh --rows 1-5`
     - Commits all 5 suites on `feat-x`:
       - `scripts/test-rowsleaf.sh` and `scripts/lib/test-librows.sh` echo `SHOULD-NOT-DISPATCH` and `exit 1`.
       - `scripts/test-boolrows.sh` asserts `[[ -z "${SOLEUR_TEST_FORCE_ALL:-}" ]]` (proving `SOLEUR_TEST_FORCE_ALL=1` did NOT leak into member execution!) and `exit 0`.
       - `scripts/test-labelrows.sh` and `scripts/test-declrows.sh` `exit 0`.
     - Asserts:
       - `LANE_RC == 0` and `verdict=PASS`
       - `member=test-rowsleaf tier=branch verdict=SKIP` + `reason=rows-split` and `! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT"`
       - `member=test-librows tier=branch verdict=SKIP` + `reason=rows-split`
       - `member=test-boolrows tier=branch verdict=PASS`, `member=test-labelrows tier=branch verdict=PASS`, `member=test-declrows tier=branch verdict=PASS`.
  2. **Degraded enumerate fail-to-coverage (`new_fixture a13h`):** Stub `scripts/test-all.sh` emits the `--rows` record for `scripts` and exits `1` on `webplat`; `scripts/test-rowsleaf.sh` exits `1`. Asserts `LANE_RC == 1`, `membership-probe=degraded`, and `member=test-rowsleaf tier=branch verdict=RED` (skip disabled when `MEMBERSHIP_OK=0`).
  3. **Live `scripts/test-all.sh` producer parity:** Runs `SOLEUR_TEST_FORCE_ALL=1 bash "$REPO_ROOT/scripts/test-all.sh" --enumerate-commands scripts` into a file under `$TESTROOT` (guarded with `assert_fixture_dir`) and asserts that `SUITE_COMMAND` lines carrying `\t--rows\t` exist for both `scripts/test-all-affected.test.sh` and `scripts/lint-orphan-test-suites.test.sh`.
- **Arm 15(b) — `run_bounded()` `-k 10` argv contract, mutant kill, and `rc=137` `TIMEOUT` scoring:**
  1. Synthesized fixture (`new_fixture a15b`) with `$FD/bin/timeout` stub prepended to `PATH` that appends `"$*"` to `$FD/timeout.argv`, strips `-k <n>` if present and `<secs>`, and `exec`s `"$@"`. Run `run_lane` with `PREPUSH_LANE_MEMBER_TIMEOUT=7` and `PATH="$FD/bin:$PATH"`. Assert `LANE_RC == 0`, `verdict=PASS`, and `grep -qE '^-k 10 7 ' "$FD/timeout.argv"`.
  2. **Mutant kill:** Splice `-k 10 ` out of `run_bounded()` in `$FD/lane-nok-mutant.sh` (verify `! cmp -s "$SUT" "$MUT"` so a moved anchor FATALs exit 2; copy `scratch-root.sh` and `affected-glob.sh` with two single-file `cp` calls), run the same shim probe writing `$FD/timeout-mut.argv`, and assert `! grep -qE '^-k 10 7 ' "$FD/timeout-mut.argv"`.
  3. **`rc=137` SIGKILL escalation verdict (`new_fixture a15c`):** Stub `$FD/bin/timeout` passes through `git` and `test-all.sh` invocations and exits `137` when running the member (`slow-kill`). Assert `LANE_RC == 1`, `member=slow-kill tier=fast verdict=TIMEOUT`, and terminal `verdict=RED`.
- **Anti-vacuity floor:** Bump `MIN_ASSERTED` at the bottom of `scripts/pre-push-ratchet-lane.test.sh` from `114` to match the exact new `ASSERTED` total (expected `123`–`125`; set to the exact verified count).
- **Authoring constraints to honour during edit:**
  - `assert_fixture_dir` before every new fixture file/dir write (including `$FD/bin`, `$FD/timeout.argv`, `$TESTROOT/live-enum.txt`).
  - File-operand `grep` only (never `producer | grep -q` under `set -o pipefail`).
  - Single-source `cp` destinations only (never multi-source `cp a b "$dir/"`).
  - Synthesized fixtures only (`cq-test-fixtures-synthesized-only`); no new `knowledge-base/<subdir>` literals.

### Edge-Case Matrix

| Edge Case | Handling |
|---|---|
| `--rows`-split suite behind `_diff_touches --pr-gated` | `SOLEUR_TEST_FORCE_ALL=1` on `--enumerate-commands` forces `SUITE_COMMAND` emission (never `SUITE_COMMAND_DECLINED`) |
| `SOLEUR_TEST_FORCE_ALL=1` leaking to member/branch suites | Scoped strictly to the enumerate subshell; `LANE_ENV` stays clean |
| Trailing boolean `--rows` flag (`bash foo.test.sh --rows`) | Does not match `*$'\t--rows\t'*`; suite still dispatches |
| Label named `--rows` (`SUITE_COMMAND\t--rows\tbash\tfoo.test.sh`) | `_erest` strips `SUITE_COMMAND<TAB>` and `_eargv` strips `<label><TAB>`; does not match |
| `SUITE_COMMAND_DECLINED` row containing `--rows` | Filtered out by `[[ "$_eline" == "SUITE_COMMAND"$'\t'* ]] || continue` |
| `*/lib/*` suite registered with `--rows` | Checked in `ROWS_SPLIT_FILES` before `SCRIPTS_FILES` -> `reason=rows-split` |
| Suite in BOTH `MEMBER_FILES` and `ROWS_SPLIT_FILES` | `MEMBER_FILES` checked first -> `reason=in-member-table` (already evaluated) |
| `--enumerate-commands` fails on any group (`MEMBERSHIP_OK=0`) | `ROWS_SPLIT_FILES` skip disabled -> fail toward coverage with `membership-probe=degraded` |
| Host without `timeout` / `gtimeout` (stock macOS) | `TO_BIN=""` falls back to bare `"$@"` with existing `bounds=unbounded reason=no-timeout-binary` receipt |
| Child ignores `SIGTERM` on timeout | `timeout -k 10` delivers `SIGKILL` after 10s -> `rc=137` -> `mv=TIMEOUT` -> lane `RED` (exit 1) |

## User-Brand Impact

- **If this lands broken, the user experiences:** No external product user impact; internally, Soleur developers and autonomous PR pipelines would either see false-RED pre-push timeouts when touching `--rows`-split test suites or miss a genuine branch-touched suite regression if the skip matcher were overly broad (still caught by CI required `test`, ADR-183).
- **If this leaks, the user's data / workflow / money is exposed via:** No external user data, credentials, or production surface is touched — this script runs exclusively in local developer / agent git worktrees with `env -i` credential scrubbing.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** `none` rather than `single-user incident` because `scripts/pre-push-ratchet-lane.sh` is a local pre-push developer tooling script with zero production runtime or customer-facing surface, and CI's required `test` job remains the merge gate (ADR-183).

## Observability

```yaml
liveness_signal:
  what: "Per-push RATCHET_LANE receipt stream (per-member verdict/reason lines + terminal RATCHET_LANE verdict= line)"
  cadence: "per-push / per-ready invocation (lefthook pre-push and ship ready-run-wait)"
  alert_target: "Pushing developer or autonomous ship pipeline (blocking non-zero exit code 1 or 2)"
  configured_in: "lefthook.yml:585, scripts/hooks/pre-push:57, plugins/soleur/skills/ship/references/ready-run-wait.md:91"

error_reporting:
  destination: "stderr/stdout receipt stream and retained member logs under $(git rev-parse --git-common-dir)/ratchet-lane/"
  fail_loud: "RATCHET_LANE member=<name> tier=branch verdict=SKIP seconds=0 reason=rows-split; RATCHET_LANE membership-probe=degraded reason=enumerate-failed skips=disabled; RATCHET_LANE member=<name> tier=<t> verdict=TIMEOUT seconds=<n>; terminal RATCHET_LANE verdict=RED|ABORT"

failure_modes:
  - mode: "--enumerate-commands probe fails or times out"
    detection: "MEMBERSHIP_OK flips to 0 and emits RATCHET_LANE membership-probe=degraded reason=enumerate-failed skips=disabled"
    alert_route: "Pushing developer / ship pipeline stdout; lane fails toward coverage (disables skips)"
  - mode: "Member or git subprocess ignores SIGTERM past timeout"
    detection: "timeout -k 10 escalates to SIGKILL (rc=137), mapped to verdict=TIMEOUT and retained log path"
    alert_route: "Pushing developer / ship pipeline exits 1 with RATCHET_LANE verdict=RED"
  - mode: "Host lacks timeout and gtimeout binaries"
    detection: "Lane emits RATCHET_LANE bounds=unbounded reason=no-timeout-binary on receipt"
    alert_route: "Pushing developer stdout (documented portability fallback)"

logs:
  where: "Stdout receipt lines plus retained non-PASS member logs in .git/ratchet-lane/<YYYYMMDD-HHMMSS>-<member>.log"
  retention: "Local repository gitdir until manually cleaned or worktree deleted"

discoverability_test:
  command: "bash scripts/pre-push-ratchet-lane.sh --print-members"
  expected_output: "lint-trap-tempfile-ownership"
```

## Guard Contract

### Guard 1 — Branch-touched `--rows`-split skip and non-skip discrimination

**Property.** The branch-touched tier of `scripts/pre-push-ratchet-lane.sh` skips a touched `scripts` suite with `reason=rows-split` if and only if `MEMBERSHIP_OK == 1` and a `SUITE_COMMAND` record from `scripts/test-all.sh --enumerate-commands scripts` carries `\t--rows\t` in its argv (fields 3..N) for that suite file.

**Assembly.** Every branch-touched suite path flows through a single chokepoint in `scripts/pre-push-ratchet-lane.sh`: the `--enumerate-commands` membership loop (`for _grp in scripts bun webplat infra scripts-heavy`) populates `ROWS_SPLIT_FILES`, `SCRIPTS_FILES`, and `NONSCRIPTS_FILES` under `SOLEUR_TEST_FORCE_ALL=1`, and the branch-touched dispatch loop consults `ROWS_SPLIT_FILES[$bf]` gated by `MEMBERSHIP_OK == 1` across both the `*/lib/*` branch and the regular suite branch.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `ROWS_SPLIT_FILES` skip check (or drop `SOLEUR_TEST_FORCE_ALL=1` from the enumerate probe when `--rows` arms are `--pr-gated`) | RED (Arm 13vii: `test-rowsleaf.sh` dispatches and fails instead of skipping with `reason=rows-split`) |
| 2 | Match `--rows` anywhere on the line (including field 2 label, trailing boolean `--rows`, or `SUITE_COMMAND_DECLINED` rows) instead of argv `\t--rows\t` on `SUITE_COMMAND` | RED (Arm 13vii: `test-boolrows.sh`, `test-labelrows.sh`, or `test-declrows.sh` falsely skips instead of `verdict=PASS`) |
| 3 | Skip `ROWS_SPLIT_FILES` without checking `MEMBERSHIP_OK == 1` when a later group's enumeration fails | RED (Arm 13vii degraded check: `test-rowsleaf.sh` skips instead of running under `skips=disabled`) |
| 4 | Add `SOLEUR_TEST_FORCE_ALL=1` to `LANE_ENV` instead of scoping it to `--enumerate-commands` | RED (Arm 13vii: `test-boolrows.sh` fails its `[[ -z "${SOLEUR_TEST_FORCE_ALL:-}" ]]` assertion) |

### Guard 2 — Bounded execution SIGKILL escalation (`run_bounded -k 10`)

**Property.** Every bounded command dispatched through `run_bounded()` in `scripts/pre-push-ratchet-lane.sh` passes `-k 10` before the duration argument to `$TO_BIN` (`timeout` or `gtimeout`) and scores an escalated `rc=137` member exit as `verdict=TIMEOUT` -> lane `RED` (exit 1).

**Assembly.** All six bounded subprocess dispatches in `scripts/pre-push-ratchet-lane.sh` (fetch, worktree add, merge, fast/conditional member dispatch, enumerate probe, branch-touched suite dispatch) funnel through the single `run_bounded()` function (`scripts/pre-push-ratchet-lane.sh:243-252`), and member/branch exit-code scoring funnels through the `case "$mrc" in 0) ... 124|137) mv=TIMEOUT ;;` blocks.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `-k 10` from `"$TO_BIN" -k 10 "$_secs" "$@"` in `run_bounded()` | RED (Arm 15b shim assertion + explicit mutant check fails on missing `-k 10 7 `) |
| 2 | Change `124\|137) mv=TIMEOUT` to `124) mv=TIMEOUT` so SIGKILL escalation is no longer classified as `TIMEOUT` | RED (Arm 15b `rc=137` arm fails asserting `member=slow-kill tier=fast verdict=TIMEOUT`) |
| 3 | Drop the `ASSERTED` floor or skip invoking `run_bounded` on member dispatch | RED (Arm 15b sees no `timeout.argv` record for member dispatch; `MIN_ASSERTED` catches dropped assertions) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Fix `scripts/pre-push-ratchet-lane.sh` in a small standalone PR on `origin/main` so its branch-touched tier skips `--rows`-split suites (detected via `scripts/test-all.sh --enumerate-commands scripts` carrying `\t--rows\t`, matching its `scripts-heavy` skip rationale)" | Implementation Details §2 (`scripts/pre-push-ratchet-lane.sh`), Guard 1, Test Scenarios 1–5 | mapped |
| 2 | "and adds `-k 10` to `timeout` in `run_bounded()`." | Implementation Details §1 (`scripts/pre-push-ratchet-lane.sh`), Guard 2, Test Scenarios 6–8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/pre-push-ratchet-lane.sh` (`ROWS_SPLIT_FILES` + `\t--rows\t` detection + `reason=rows-split` skip) | "Fix `scripts/pre-push-ratchet-lane.sh` in a small standalone PR on `origin/main` so its branch-touched tier skips `--rows`-split suites (detected via `scripts/test-all.sh --enumerate-commands scripts` carrying `\t--rows\t`, matching its `scripts-heavy` skip rationale)" | asked |
| `scripts/pre-push-ratchet-lane.sh` (`SOLEUR_TEST_FORCE_ALL=1` scoped to `--enumerate-commands` probe) | — | inferred — justification: empirically verified that both live `--rows` suites and all 3 `scripts-heavy` suites sit behind `_diff_touches --pr-gated` and emit `SUITE_COMMAND_DECLINED` without `SOLEUR_TEST_FORCE_ALL=1`; without it, `--enumerate-commands` cannot reliably see `--rows` registrations when `_diff_touches` declines |
| `scripts/pre-push-ratchet-lane.sh` (`-k 10` in `run_bounded()`) | "and adds `-k 10` to `timeout` in `run_bounded()`." | asked |
| `scripts/pre-push-ratchet-lane.test.sh` (Arms 13vii, 15b, and `MIN_ASSERTED` bump) | — | inferred — justification: required by repo TDD / Guard Contract verification (`scripts/pre-push-ratchet-lane.test.sh` is the dedicated unit/guard battery for `scripts/pre-push-ratchet-lane.sh` and enforces `MIN_ASSERTED`) |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 | Estimated changed lines: ~125
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (`run_bounded` `-k 10`):** `scripts/pre-push-ratchet-lane.sh` (`run_bounded()` at lines 242–252) invokes `"$TO_BIN" -k 10 "$_secs" "$@"` when `TO_BIN` is non-empty, preserving the bare `"$@"` fallback when `TO_BIN` is empty.
- [ ] **AC-2 (`--rows`-split detection via `--enumerate-commands scripts`):** `scripts/pre-push-ratchet-lane.sh` runs `--enumerate-commands` with `SOLEUR_TEST_FORCE_ALL=1` scoped solely to the enumerate command (never in `LANE_ENV`), keeps `for _grp in scripts bun webplat infra scripts-heavy; do` intact, and records suite paths from `scripts` `SUITE_COMMAND` lines whose argv (fields 3..N) carries `$'\t--rows\t'` into `ROWS_SPLIT_FILES`.
- [ ] **AC-3 (Branch-touched skip & fail-to-coverage):** When `MEMBERSHIP_OK == 1` and a branch-touched suite (regular or `*/lib/*`) is in `ROWS_SPLIT_FILES` (and not already in `MEMBER_FILES`), the branch-touched tier skips it with `RATCHET_LANE member=<name> tier=branch verdict=SKIP seconds=0 reason=rows-split` without executing it. When `MEMBERSHIP_OK == 0`, skipping is disabled (fail toward coverage).
- [ ] **AC-4 (Non-matching controls still run):** A `scripts` suite with trailing boolean `--rows` (no range arg), a label named `--rows`, or only a `SUITE_COMMAND_DECLINED` row is NOT added to `ROWS_SPLIT_FILES` and still executes in the branch-touched tier.
- [ ] **AC-5 (Tests & anti-vacuity floor):** `scripts/pre-push-ratchet-lane.test.sh` includes Arm 13(vii) and Arm 15(b) with mutation checks, bumps `MIN_ASSERTED` in lockstep, and passes `bash scripts/pre-push-ratchet-lane.test.sh` with 0 failures.
- [ ] **AC-6 (Repo ratchets & lints green):** `bash -n scripts/pre-push-ratchet-lane.sh scripts/pre-push-ratchet-lane.test.sh`, `shellcheck` (if installed), `python3 scripts/lint-shell-capture-exit.py --baseline scripts/lint-shell-capture-exit.baseline.txt`, `bash scripts/lint-shell-trace-credential-refusal.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash plugins/soleur/test/fixture-cd-containment.test.sh`, `bash plugins/soleur/test/git-env-list-parity.test.sh`, and `bash plugins/soleur/test/changed-path-readers.test.sh` all exit 0.

## Test Scenarios

1. **[unit] `--rows`-split regular suite skips without dispatching:** Given a fixture repo whose branch touches `scripts/test-rowsleaf.sh` (exit 1) and whose stub `scripts/test-all.sh --enumerate-commands scripts` (only when `SOLEUR_TEST_FORCE_ALL=1`) emits `SUITE_COMMAND\tscripts/rowsleaf-a\tbash\tscripts/test-rowsleaf.sh\t--rows\t1-5`, when `pre-push-ratchet-lane.sh` runs, then it exits 0, emits `member=test-rowsleaf tier=branch verdict=SKIP` with `reason=rows-split`, and never executes `test-rowsleaf.sh`.
2. **[unit] `--rows`-split `*/lib/*` suite skips cleanly:** Given the same fixture also touches `scripts/lib/test-librows.sh` (exit 1) enumerated with `\t--rows\t1-4` under `scripts`, when the lane runs, then it emits `member=test-librows tier=branch verdict=SKIP` with `reason=rows-split` (not `reason=lib-not-registered` and not dispatched).
3. **[unit] Non-matching `--rows` shapes still dispatch & `SOLEUR_TEST_FORCE_ALL` does not leak:** Given the fixture also touches `scripts/test-boolrows.sh` (enumerated with trailing `\t--rows`, asserts `SOLEUR_TEST_FORCE_ALL` is unset), `scripts/test-labelrows.sh` (label `--rows`), and `scripts/test-declrows.sh` (only in `SUITE_COMMAND_DECLINED`), when the lane runs, then all three dispatch and record `tier=branch verdict=PASS`.
4. **[unit] Degraded enumerate disables `--rows` skips:** Given a fixture where `scripts/test-all.sh --enumerate-commands scripts` emits a `\t--rows\t` record for `scripts/test-rowsleaf.sh` (exit 1) but `--enumerate-commands webplat` exits 1, when the lane runs, then it emits `membership-probe=degraded` and dispatches `test-rowsleaf.sh` (`verdict=RED`, exit 1).
5. **[integration] Live runner producer parity:** Given the real `scripts/test-all.sh`, when `SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands scripts` runs, then stdout contains `SUITE_COMMAND` lines carrying `\t--rows\t` for both `scripts/test-all-affected.test.sh` and `scripts/lint-orphan-test-suites.test.sh`.
6. **[unit] `run_bounded()` passes `-k 10` to `$TO_BIN`:** Given a stub `timeout` first on `PATH` recording its argv and `PREPUSH_LANE_MEMBER_TIMEOUT=7`, when the lane runs, then the recorded argv contains a line matching `^-k 10 7 `.
7. **[unit] Mutant without `-k 10` fails the argv check:** Given a copy of `scripts/pre-push-ratchet-lane.sh` with `-k 10 ` removed from `run_bounded()`, when run against the same `timeout` shim, then `^-k 10 7 ` does not match.
8. **[unit] Escalated `rc=137` scores `TIMEOUT` -> lane `RED`:** Given a stub `timeout` returning `137` on member dispatch, when the lane runs, then it exits 1 and emits `member=slow-kill tier=fast verdict=TIMEOUT` and terminal `verdict=RED`.
