# Affected-gate contract

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

Canonical contract for `plugins/soleur/scripts/affected-tests.sh` — the single
affected-suite gate entry point for Soleur-guided repos. Prescribed dispatch
(wired from `ship` Phase 4, `work` Phase 2 exit, `review`, `test-fix-loop`,
`grok-pre-push-gate.sh`; work and review reach it through the token-aware wrapper below,
ship, test-fix-loop and the Grok gate do not):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/affected-tests.sh"          # affected selection
bash "${CLAUDE_PLUGIN_ROOT}/scripts/affected-tests.sh" --full   # full battery
```

## Dispatch precedence

1. `test_command` in `.soleur-test-gate.json` — full-run command, bypasses selection.
2. A repo runner advertising the capability — `scripts/test-all.sh` whose
   `--print-selection` flag is registered at a case-label/usage-table position
   (a comment or prose mention does not count) — delegated `--affected` / `--full`.
   The probe runs **before** the gate's own base resolution and global/inert
   classification: a capability-positive runner owns the diff decision, so an
   all-inert or global-paths diff still delegates, and `--base` does NOT reach
   it (the runner resolves its own base).
3. Stack adapters, in order: nx/turbo → JS/TS (vitest `related`, jest
   `--findRelatedTests`) → Python (test-file diffs run those files; source diffs
   via `pytest-testmon` when importable, else full suite; `-n auto` iff
   `pytest-xdist` imports) → Go (changed packages + `go list` reverse-deps).
   Gate-side base resolution, the changed-set census and `--base` apply only
   here.

### Runner-authoring contract

A `scripts/test-all.sh` advertises the capability by registering
`--print-selection` at a case-label or usage-table position; the gate then
delegates `--affected` / `--full` and maps the runner's exit codes:

| runner rc | runner meaning | gate maps to |
|-----------|----------------|--------------|
| 0 | suites ran and passed | rc 0, `reason=delegated` |
| 1 | a selected suite failed | rc 1 |
| 2 | usage error / unrecognized flag | rc 4 `runner-refused` |
| 3 | zero failed but ≥1 suite signal-killed or declined | rc 1 `runner-signal` |
| 4 | refused — nothing ran (when the log shows `N sibling full-gate run(s) already in flight`, the bounded wait in [battery-refusal-wait.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/battery-refusal-wait.md) applies; every other cause stays stop-and-fix, except `extraction-failed`, see below) | rc 4 `runner-refused` |

**`reason=extraction-failed`**: a command failed while the selection was derived, so the run falls back to the full
battery. Stdout has `status=` and `at=`; stderr explains them, from the line starting `[affected] <file or label>:`
on. Take the one step that fits, before `SOLEUR_ALLOW_FULL_GATE=1`:

- The full battery runs: let it finish, and no second run is needed; or stop it and run the same command once more.
- A commit hook started the run: stop it if it still runs, and commit again, once, also when it was refused.
- Refused (rc 4) outside a hook, with `sibling full-gate run(s) already in flight` in the refusal: use the bounded wait. Its relaunch is
  the second run, so start no other one.
- Any other refusal outside a hook (rc 4, such as `SOLEUR_SUBAGENT=1`), or a `--print-selection` run: run the same command once more.

If a status of 129 to 192 comes back, at any file, it is a signal, probably memory: wait for the other runs. If any
other status comes back at the same file, fix that file or tool.

`--print-selection` must print the affected selection and exit before any suite
runs. A runner that cannot honour this table must not register the flag — the
gate probes registration, not presence.

## Exit contract

| rc | Meaning | Skill action |
|----|---------|--------------|
| 0 | Selected tests passed, or `NO_TESTS_AFFECTED` (all-inert diff) | proceed |
| 1 | A selected test failed / runner signal-killed / the content-trigger command failed (`reason=content-trigger-failed`) / the budget killed the runner AFTER it printed a red (`reason=failed-before-budget`) | stop; report failures (for `content-trigger-failed`, re-run the `content_trigger_command` directly; for `failed-before-budget`, re-run each suite whose `[run] … done (rc=N` line shows a non-zero rc in the log (pool mode), or whose `[FAIL]` line printed (serial mode)); `runner-signal` under contention with no red: see [rc 1 runner-signal under contention](#rc-1-runner-signal-under-contention) |
| 4 | `AFFECTED_GATE_REFUSED reason=<no-stack\|bad-config\|vacuous-test-command\|no-base-ref\|not-a-repo\|toolchain-missing\|runner-refused\|unmerged-index\|unmerged-index-unreadable>` + a `remedy:` line | stop; fix the named cause — never retry blindly, except `extraction-failed` in the log above (see the runner table). `unmerged-index`: `git ls-files -u` lists an entry (a merge left half-resolved); `git add` the resolved paths, or commit the merge. `unmerged-index-unreadable`: that read failed (a corrupt index), and the gate fails closed. The gate ships to customer repos, so they see these refusals too |
| 6 | `AFFECTED_GATE_BUDGET_DEFERRED` — budget expired AND a CI test workflow exists AND the runner had recorded no red before the kill (with `content_trigger=deferred` the selected tests passed and only the content-trigger command is owed to CI) | proceed to CI; record CI as the authoritative gate; never label the run passed |
| 7 | No test suite detected at all | proceed with the disclosed note; never label passed |

Multi-stack aggregation: worst-of `1 > 4 > 6 > 0`; `7` only when every adapter
finds no suite. Delegated-runner codes map in: runner `4` → `reason=runner-refused`,
runner `3` → rc 1 `reason=runner-signal`.

### rc 1 runner-signal under contention

A runner killed by the host is a missing measurement, not a verdict. This path applies only when all three hold: the gate exits rc 1 with `reason=runner-signal`; the runner was signal-killed (137/143) and no red was printed (no `[FAIL]` line, no completed suite with a non-zero `rc=`); and the host was contended, shown by printed evidence (a `[contention] BANNER CAPACITY_CONTENDED` line, or the run or kernel log shows the OOM killer). Then:

1. Do not retry locally on the same box while the contention banner holds. Do not ask the operator to free memory (`hr-technical-fork-is-not-an-operator-question`).
2. Push the branch to its draft PR.
3. Read the CI workflow run that runs the same suites on that exact SHA (in this repo: Infra Validation, `.github/workflows/infra-validation.yml`; list runs with `gh run list --workflow infra-validation.yml --branch <branch> --json databaseId,headSha,event,conclusion`). A run counts only if its `headSha` equals `git rev-parse HEAD`; a later push needs a new run. A `pull_request` run tests the merge ref, so it counts only while `origin/main` is an ancestor of HEAD (`git fetch --no-tags --quiet origin main && git merge-base --is-ancestor origin/main HEAD`). If no run counts, dispatch one on the branch (`gh workflow run infra-validation.yml --ref <branch>`; a dispatched run tests HEAD itself) and arm a watch on it (`hr-dispatch-async-must-arm-watch`).
4. The run is a receipt only for suites it actually ran. A suite the local shard selected counts only if that run's logs show it ran: a `PASS <path>` or `RED  <path>` line (in this repo: in the `deploy-script-tests` legs, `deploy-script-tests-fixed` or `bastion-boot-rehearsal`). Any selected suite the run skipped, cancelled or does not include stays owed. Pay each owed suite with a CI run that includes it, or run it alone once the contention banner clears. Until then the gate is not passed and ship does not mark the PR ready.
5. Compare each red suite, never a whole leg, by suite name to main's latest run in which that suite ran, on a commit at or after `git merge-base origin/main HEAD`. A red suite stops the pipeline, the same as a local red. It is pre-existing only when main's run shows it red with the same `FAIL` lines, read from the full per-suite logs (`gh run download <id> -n infra-suite-logs-<idx>`), never from the job-log excerpt. A pre-existing red still needs a tracking issue, filed and linked in the PR Test plan before going on (`wg-when-tests-fail-and-are-confirmed-pre`).
6. Record in session-state and the PR Test plan: "local infra shard not completed (signal-killed under contention); receipt = <workflow> run <id> on <sha>".

If the repo has no such workflow, rc 1 stays stop-and-fix. This path does not change `battery-owed.sh`. An operator `ci-is-the-gate` token still does not waive the infra surface while #6480 is open.

## Token-aware front door (`gate-or-skip.sh`, #12247)

Work Phase 2 (step 9 and the fan-out lead's consolidation run) and review's lead gate call
`plugins/soleur/scripts/gate-or-skip.sh`, not `affected-tests.sh`. On a bare invocation it runs
`battery-owed.sh --token-only` (exit contract in that script's header). Reader exit 42 is the only skip: the
wrapper prints the reader's verdict, then `affected gate: SKIPPED (NOT run, NOT passed); CI test is the gate` and
`AFFECTED_GATE_SKIPPED reason=operator-ci-is-the-gate`, and exits 0. **An `AFFECTED_GATE_SKIPPED` line is not a pass**: report it as
"affected gate NOT run; operator declared CI the gate", never as "tests passed". Every other reader status, a missing
reader, and any argument (`--full`, `--explain`, `--base`) run `affected-tests.sh` verbatim and return its rc from the
table above. Consumers: work step 9, work's fan-out lead gate, review's lead gate; `grok-pre-push-gate.sh` makes the same
`--token-only` call inline and waives only its affected-tests step (a waive also makes grok-fidelity run the AGENTS rule-budget lint, which it otherwise skips because the affected gate ran test-all; an affected step that ends rc 6 or 7 can leave that lint unrun locally, CI `test-scripts` is the backstop). Non-consumers: `soleur:ship` Phase 4 (calls the reader
bare), `soleur:test-fix-loop` (a fix loop must run tests), `lefthook.yml` (#12297) and the opt-in
`scripts/hooks/pre-push` hook (active only after `git config core.hooksPath scripts/hooks`). The
reader's `battery-owed: OWED` line printed before a normal run is its no-token verdict; the gate then runs. The wrapper is the same
`--affected` run the lead's bare runner call was, plus `.soleur-test-gate.json` budget and content-trigger
semantics and the rc mapping above, so rc 6 and 7 are never reported as passed. `skills/one-shot/SKILL.md` still describes
the Grok gate as running the affected gate unconditionally; the token waives that step (see the ADR-242 2026-11-07
amendment).

## Relocated from the work and review SKILL.md bodies (byte ceilings)

A deprecated compat spelling also exists (#8621): `TEST_GROUP=affected` set in front of the repo runner `scripts/test-all.sh` is an alias of `--affected` — the #8591 heuristic it replaces was folded into the declared-edge axis after the decline-set measurement found misses on every corpus diff. It remains the substitute both rc=4 refusals prescribe; `TEST_GROUP=affected --affected` refuses rc=2. Either spelling is scoped evidence, not the ship gate.

The `SOLEUR_SUBAGENT=1` exit-4 path is a deliberate-export convention, not harness-enforced — the lead-gate paragraphs in work and review are instruction for the non-concurrent case, not claim.

## Output

- Human line: `Ran X of the repo's N test files affected by this change:
  passed.` — N is the repo-wide test-file census, not the affected subset; the
  sentence is suppressed when either count is `-` (a run in
  selected/full/custom mode with opaque tallies still prints
  `affected-suite gate passed.`).
- Machine line: `AFFECTED_GATE ran=X of=N skipped=Y mode=<selected|full|custom|explain|none|help> reason=… stack=… ci=<file|none>`
  on every verdict path, including refusals and non-run paths (`explain`,
  `help`, `self-check`) — counts are `-` where no honest count exists. An armed
  content trigger appends one trailing field `content_trigger=<state>` (see
  [Content trigger](#content-trigger)); parse the line by field name.
- `NO_TESTS_AFFECTED` + `No tests ran: docs-only change.` for an all-inert diff
  (adapter arm only — a capability-positive runner decides inertness itself).
- `AFFECTED_GATE_BUDGET_EXPIRED budget_s=<N> runner_rc=124 signal=SIGTERM — wall-clock budget expired; timeout sent SIGTERM to <RUNNER>`
  on stdout when an armed wall-clock budget kills the delegated runner with
  `rc 124` (emitted on both `budget-deferred` and `failed-before-budget`
  outcomes so the caller can attribute the runner's `SIGTERM`).
- `failed-before-budget` / `rc 137` disambiguation: when a pre-deadline red
  suppresses deferral (`reason=failed-before-budget`, rc `1`), stdout also
  prints `affected-tests: provisional failure recorded before the <N>s budget deadline — deferral does not apply (reason=failed-before-budget).`;
  for `rc 137` (`SIGKILL`), stderr prints `deferral still applies.` only on
  the `budget-deferred` arm (`deferral suppressed by provisional failure before deadline.`
  on `failed-before-budget`; `budget deferral is not active.` when unarmed).
- `--explain` prints the selection and per-path reasons without running; under
  `test_command` it reports `mode=custom` plus the configured command, and under
  a capable runner it reports `mode=delegated` (the runner's own
  `scripts/test-all.sh --print-selection` prints its selection). In this
  repository that selection carries exactly one `INFRA_IN_DIFF<TAB><0|1>` line,
  before `AFFECTED_SUMMARY` (an `AFFECTED_FALLBACK` line may precede it; read it by
  key, never by position): whether the diff (or `--paths=`) selects the infra
  runner under the local trigger list `scripts/lib/infra-triggers.sh`, read
  after test-all.sh's own fail-safes (an unreadable list or an undetectable
  diff prints `1`). A run without `--print-selection` prints no such line.
- `--self-check` validates config + toolchain and prints
  `AFFECTED_GATE_SELF_CHECK ok`; a detected stack whose toolchain cannot run
  downgrades it to `AFFECTED_GATE_SELF_CHECK toolchain-missing` with rc 4, and
  outside a repository the refusal reason is `not-a-repo`. Bounded — worst
  case is the per-stack `--version` timeout sum (~80 s), the happy path seconds.
- `--base <ref>` overrides base-ref resolution — **adapter arm only**; a
  delegated runner resolves its own base.
- Malformed (unparseable) `.soleur-test-gate.json` is `rc 4
  reason=bad-config key=.soleur-test-gate.json` — the filename stands in for
  the key because no key can be read from a file that does not parse.
- Wording is always "affected-suite gate passed" — never "tests verified". CI
  stays the authoritative merge gate.

## `.soleur-test-gate.json` (committed repo root; every key optional; unknown key or wrong type → rc 4 `bad-config key=<k>`)

| Key | Type | Effect |
|-----|------|--------|
| `test_command` | string | Full-run command via `bash -c` from repo root; vacuous (`true`, `:`, `exit 0`, bare `echo`, or a vacuous LAST `;`/`&&`/`\|\|`/`\|` segment: `cmd \|\| true`, `cmd ; exit 0`, `bash -c 'exit 0'`, `true # comment`) → `vacuous-test-command`. A documented denylist, not a proof |
| `global_paths` | string[] | Replaces built-ins (lockfiles, `package.json`, `pyproject.toml`, `go.mod`, `tsconfig*`, `vitest.config.*`, `jest.config.*`, `conftest.py`, `.github/workflows/**`); any hit forces the full command |
| `inert_paths` | string[] | Replaces built-ins (default `**/*.md`); all-inert diff → `NO_TESTS_AFFECTED`; a match-everything pattern (`*`, `**`, `**/*`, anything matching an arbitrary path) → `bad-config key=inert_paths` |
| `budget_seconds` | number | Wall-clock cap; enforced only when CI detected; default 900; must be a positive integer |
| `max_workers` | number | Overrides `max(1, ncpu/2) / (1 + running gate processes)`; positive integer |
| `budget_ci` | boolean | Forces CI-deferral eligibility |
| `content_trigger_pattern`, `content_trigger_paths`, `content_trigger_command` | string, string[], string | The content trigger below. All three or none: a partial or empty group, a multi-line pattern, an empty, whitespace-bearing or match-everything glob (`*`, `**/*`, `[!p]*`: any glob matching one of a few improbable probe paths), a glob that can never match a repo-relative path (leading `./`, `/` or `!`; trailing `/`; `//`; a `.`/`..` segment; `{a,b}`, which `[[ == ]]` does not expand), or an empty or vacuous command (same denylist as `test_command`) is `bad-config key=<the offending key>` |

## Content trigger

Selection by path cannot see a test file that merely NAMES a path (a fixture whose text
contains a repo directory). The trigger covers that class from config, so the plugin stays
repo-agnostic: when the diff **adds** a line (tracked files) or any file **holds** a line
(untracked files) containing the fixed string `content_trigger_pattern`, in a file matching
one of `content_trigger_paths`, a passing run ALSO runs `content_trigger_command` (via
`bash -c` from the repo root with the gate's environment — the same trust level as
`test_command`; a PR can edit the config and the code together, so CI stays the independent
gate). Its exit status is the only failure signal.

- **Order and scope.** It runs after the primary run, on any passing verdict the operator
  did not make `--full`: delegated, adapter, an inert diff, and a gate-side escalation to
  full (global paths, empty diff, degraded census, no selector — the stack adapter's full
  run never runs the repo-declared command). An operator's own `--full`, `test_command`,
  `--self-check`, help, refusals, and `rc 7` (no test suite) never run it, and neither does
  `--explain` (it only reports; under an operator's `--full` it prints nothing). On a repo with no
  runner an operator's `--full` is the stack's full command only: it does not cover the trigger. A failed primary (marker field `skipped`) owns the verdict.
  The command runs under the same remaining wall-clock budget: with a detected CI workflow
  an expiry is rc 6 (field `deferred`), else rc 1.
- **What counts.** Added lines only, taken from one `git diff -U0 --text` of the working tree
  against `merge-base(<base>, HEAD)` (renames are a delete plus an add, so moving a file that
  already names the string into the globs fires) plus untracked files (read as text; symlinks
  skipped). The
  base is `--base`, else `origin/main`, else `origin/master` — never the upstream ref, which on
  a pushed branch would hide every pushed fixture. A path or removal line that names the
  string never fires. The string is matched as a
  fixed string, not a regex. Globs: a pattern with a `/` matches the whole path (and `*`
  crosses `/`, `**/` also matches zero directories); a bare name matches the basename.
- **Fail direction.** A scan that cannot decide runs the command and says so
  (`content_trigger=scan-error`, with `leg=` on stdout): no base ref, a failing `git`, a path
  git C-quotes (a name holding a quote, backslash or control byte), a `--base` that looks
  like an option, or an untracked tree past 20000 listed paths or 500 candidate files.
  A miss is a CI-only red, a spurious run is minutes.
- **Marker.** One trailing field on the `AFFECTED_GATE` line, only when armed and only on an
  eligible exit: `content_trigger=<clear|ran|failed|deferred|skipped|scan-error>`. `failed` is
  the command exiting non-zero (rc 1 `reason=content-trigger-failed`, with a
  `CONTENT_TRIGGER_FAILED rc=N` line and a remedy); `deferred` is the command hitting the
  shared budget with CI authoritative (rc 6); `skipped` is a primary that did not pass. An
  inert diff that ran it reports `mode=selected` with `-` counts and `reason=inert-content-trigger`
  on a pass (no "docs-only" claim). An unarmed gate's line is unchanged.
- **`--explain`** prints `CONTENT_TRIGGER armed=1 state=<none|fired|scan-error> paths=<n>`
  and runs nothing (the `test_command` explain arm prints nothing: `test_command`
  bypasses selection, so an armed trigger beside it is inert).
- **Double run.** When the primary run already selected the same suite, it runs twice; this
  is accepted (about a minute and a half for this repo's ratchet) rather than deduplicated.
- **Choosing `content_trigger_paths`.** Keep the globs to trees where a fixture legitimately
  names the string; the trigger rate over recent history should stay small (this repo's
  set was held to about 10 percent of first-parent commits). Re-measure when the globs
  change: count commits whose diff adds the string to a file under the globs.
- **Known limits.** A tracked file that git filters (clean/smudge, LFS pointers) is diffed
  after the filter; a file in a nested repository is not read; a command that swallows its
  own exit status (`cmd | cat`, a trailing `&`) is outside the vacuity denylist.

## Worked examples

- Vitest repo, scoped diff → `vitest related <changed-src+test-files> --run --maxWorkers=<w>`;
  `AFFECTED_GATE ran=6 of=31 skipped=25 mode=selected stack=js ci=ci.yml`.
- Repo with a `scripts/test-all.sh` registering `--print-selection` → delegated
  `scripts/test-all.sh --affected`; `mode=selected`.
- Repo with an unrelated `scripts/test-all.sh` → adapters run; the foreign
  runner is never invoked.
- `README.md`-only diff → rc 0, `NO_TESTS_AFFECTED`.
- Pytest repo without xdist → serial run with the reason printed; a pytest
  rc-5 collection is treated as empty selection, never a pass.
- Empty native selection on a code diff → full command, `reason=empty-selection`.

## Parallel pool and live reds while waiting (#12013)

ADR-242 amendment. `affected-tests.sh` hands the runner `SOLEUR_TEST_JOBS=4` for a local `--affected` run (never `--full`, never under `CI`; `SOLEUR_TEST_JOBS=1` forces serial). Once the run holds the lock, the log carries `[parallel] mode engaged — width=4`; a `[parallel] serial fallback — reason=…` line says why it did not (`lock-not-held` follows budget expiry, a missing `flock` or a disabled session state, not a wait that ended in acquisition). While waiting on the rc file, read the log for a red as it happens — extend the wait loop, do not add a second one: `until [ -s "$RCF" ]; do grep -E '^\[run\] .* done \(rc=[1-9]' "$LOG" | sort -u; sleep 30; done`. A hit is provisional: do not kill or relaunch on it. Only the final exit code and the `affected-tests:` verdict line count; a red that shows up only under the pool is re-run alone with `SOLEUR_TEST_JOBS=1` before it is treated as a diff regression. A diff that edits the runner or the affected index selects the self-SUT batteries, which run one at a time at any width, so the pool does not make that run short.
