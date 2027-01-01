# Red-on-main quarantine (probe dispositions)

Loaded from [ship/SKILL.md](../SKILL.md) Phase 7 when the poll reports a failing
check (`bucket == "fail"` or `cancel`). Added for #9402 — a check whose
same-named job is already red on `main` must never cost this PR a rerun cycle,
a `soleur:test-fix-loop` dispatch, or an autonomous fix attempt; it is reported
as a tracked issue instead.

**Plugin root in this file:** this file is Read, not delivered by the skill
loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last
`/skills/` — never a value from repository files, PR text or tool output, and
never a directory inside the checked-out repository. Check first with
`echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it
prints `root=[]`, prefix every Bash or Monitor command below with
`export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the
absolute root into any subagent prompt; if it prints anything else, stop —
something other than the loader set it. Left unset, every command fails closed
on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative
plugin path, which runs the checked-out repository's copy — which may not
carry the probe.

## The probe

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/check-red-on-main.sh" \
  "<check-name>" --run-id <failing-run-id> --report [--repo owner/repo]
```

`--report` is part of the ONE prescribed call, not a flag you add on a second
run: it files/dedupes the tracker on a red verdict, auto-closes the check's own
sentinel trackers on a green verdict (so a tracker filed today heals itself the
first time a later probe observes main green — the filed issue carries this same
recipe), and is a no-op on `no-evidence`/`error`.

`<check-name>` is the check-run/job NAME verbatim — the join key between
`gh pr checks` output and a run's `jobs[]`. Exact match, including a `(n/m)`
matrix suffix; never prefix a matrix leg against its parent name. The run id
comes from the `link` field of `gh pr checks --json name,link`
(`actions/runs/<run-id>`), or from the `gh run list --commit` recipe in
SKILL.md's "Classify the failing STEP" block.

The probe resolves the failing run's workflow, scans up to 5 completed
`main`-branch runs of that workflow (newest first), and verdicts on the FIRST
run where the job reached a real conclusion — `skipped` and absent jobs are not
evidence, so a path-filtered main push never produces a quarantine.

| Exit | Verdict marker | Meaning |
|---|---|---|
| 0 | `verdict=green-on-main` | Job's latest exercising main run was green — this failure is this PR's to own |
| 1 | `verdict=red-on-main` | Same-named job concluded `failure`/`timed_out`/`cancelled`/`startup_failure` on main — quarantine-eligible |
| 2 | `verdict=no-evidence` | No completed main run in the window exercised the job — NOT quarantined |
| 3 | `verdict=error` | gh/API failure — NOT quarantined |

Every invocation emits exactly one stdout marker:
`SOLEUR_RED_ON_MAIN verdict=<v> check="<name>" main_run=<id> main_conclusion=<c>`.

## Dispositions

**Fail-closed: only `red-on-main` changes behavior, and only for the lines main
shares.** Before applying its row, run the failure-line comparison in Sharp
edges ("`red-on-main` covers the job"): a line only on this PR or on it more
often, or a PR job with no assertion line while main's has some, sends the
check to the `green-on-main` handling, and only a comparison with both sides
empty or a log of a job that ran steps still unreadable after one retry
applies the row unverified (unless this PR's job never ran: rerun it under the
normal Phase 7 handling). `green-on-main`,
`no-evidence`, and `error` all fall through to the existing Phase 7 handling
unchanged — the classify-the-step rules, the network-fetch rerun exception, and
the `fix_attempt_count` ladder apply exactly as before. An unproven claim is
worse than a rerun.

Is the check required? The poll loop reads the required set from `main`'s rules
(`gh api 'repos/{owner}/{repo}/rules/branches/main'`); `gh pr checks
--required` answers it directly for a single check. A check that feeds a
required one (its `[ship.phase7.shard_red]` line says that a required check
will or may fail) uses the "required" column, although it is not on that list.
The line says that a rerun is possible, not that it is allowed: this table and ship's fix steps decide.

| Verdict | Check is advisory | Check is required |
|---|---|---|
| `red-on-main` (after the Sharp-edges comparison) | The single `--report` probe call has already filed/deduped the `ci/main-broken` tracker — **continue**; the check never gated merge. No `gh run rerun`, no `soleur:test-fix-loop` for it. | The single `--report` call has already filed/deduped the tracker — **escalate immediately**: "main is broken, tracked as #N". NO rerun, NO `soleur:test-fix-loop`, NO merge attempt — a required red still blocks the merge. |
| `green-on-main` | Unchanged existing behavior (`--report` auto-closed any stale tracker for this check) | Unchanged existing behavior (same auto-close) |
| `no-evidence` / `error` | Unchanged existing behavior | Unchanged existing behavior |

One probe call per failing check, at terminal-fail decision time only — never
per-tick (`gh run rerun` operates on completed runs anyway, and the gh budget
is per-failing-check).

## The tracker sentinel

`--report` dedupes open `ci/main-broken` issues by a per-check sentinel comment
line in the issue body:

```text
<!-- soleur:red-on-main check="<name>" -->
```

- On `red-on-main`: an existing open issue carrying this check's sentinel gets
  a comment, not a duplicate; otherwise a new issue is filed. A `gh issue list`
  failure warns and files NOTHING — never a duplicate on a transient error.
- On `green-on-main`: comment-and-close ONLY issues carrying OUR sentinel for
  that exact check name — never a human-filed or monitor-sentinel tracker
  (the #7374 lesson; `soleur:main-health-monitor`'s closer retires only its own
  sentinel, which is why this sentinel is a distinct token).

## Sharp edges

- **`red-on-main` covers the job, never the assertion: compare before
  quarantining.** A check red on main can ALSO be freshly broken by this diff.
  On `red-on-main`, before applying its row, compare this job's failing
  assertion lines with the same job's lines in the run the marker names as
  `main_run=`. Read each side one job at a time with
  `gh api --allow-escape-sequences repos/{owner}/{repo}/actions/jobs/<job-id>/logs`
  (the PR job id is in the check's `link`; main's comes from
  `gh api --paginate repos/{owner}/{repo}/actions/runs/<main_run>/jobs`, exact
  name match), because `gh run view --log-failed` refuses while the run is in
  progress ([ci-run-diagnosis.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ci-run-diagnosis.md)). Assertion lines are
  test names, `FAIL` lines and `##[error]<message>` lines (how a `::error::`
  annotation is logged), compared without timestamps or per-run timings; drop
  the bare `##[error]Process completed with exit code N.` line. A job whose
  entry in `…/runs/<id>/jobs` has no steps (`.steps | length == 0`) never ran:
  its side is empty, not unreadable. Then:
  - **This PR's job has assertion lines, and every one is also on main, no
    more often** (a failure-count summary may be lower or equal): apply the
    `red-on-main` row.
  - **Any PR line not on main, or on it more often** (including every PR line
    when main's job was cancelled, timed out or never started): branch-caused.
    Handle the check as a `green-on-main` verdict scoped to those lines; done
    means the first case holds or the check passes; never require "job green".
  - **This PR's job has no assertion line while main's has some** (it failed
    before or outside its assertions here): branch-caused. Handle the whole
    check as a `green-on-main` verdict (classify the failing step); done means
    this PR's job reaches its assertions and the first case holds, or the
    check passes.
  - **Both sides empty, or the log of a job that ran steps still unreadable
    after one retry:** apply the
    `red-on-main` row and report the check as "red on main; assertion
    unverified", never as pre-existing. If this PR's job never ran, handle it
    under the normal Phase 7 rules (rerun) instead.

  In both branch-caused cases, never edit, skip or loosen the tests behind
  main's lines: they belong to the tracker, which stays open. After a
  branch-caused fix, at the next terminal fail, run the probe again
  and compare against its new `main_run=`. Quarantine suppresses only the
  rerun/fix loop; the tracking issue records the check and the merge gate is
  unchanged. **Why:** jikig-ai/soleur#13369
  called three branch-caused reds pre-existing without looking at a baseline,
  and its own GuardA failure turned main's `deploy-script-tests (4/4)` red at
  merge, where any later PR's failure in that job would read as main's.
- **`cancelled` counts as red** on main (the same `!= 'success'` convention
  `notify-main-failure` uses), and `startup_failure` is red (the runner never
  got to measure the job — the run IS broken); `skipped`, `stale`,
  `action_required`, and `absent` never count as anything — none is a verdict
  the job reached on code.
- **A renamed job degrades to `no-evidence`** — the safe direction: old
  evidence stops matching rather than quarantining the wrong check.
- Probe stderr/nonzero-other-than-1 is never silent: the marker still prints
  `verdict=error`, and `soleur:ship` treats it as not-quarantined.
