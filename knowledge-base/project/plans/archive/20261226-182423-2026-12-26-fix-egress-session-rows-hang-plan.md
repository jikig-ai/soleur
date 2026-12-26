---
title: "fix(ci): session-rows of egress-chain-measure kills its own runner instead of reporting"
type: fix
date: 2026-12-26
slug: fix-egress-session-rows-hang
branch: feat-one-shot-14571-session-rows-hang
issue: 14571
closes: 14571
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(ci): session-rows of egress-chain-measure kills its own runner instead of reporting

## Enhancement Summary

**Deepened on:** 2026-12-26

**Reviewed by:** CTO (two rulings), TypeScript reviewer, simplicity reviewer, advisor consult, learnings and repo research, one source study of the GitHub runner.

**What the reviews changed:**

1. The failure text now holds for every exit code. The first draft would have named the wrong row on an ordinary failure.
2. The start line is the first statement of the loop body, so ending the shared chain is not blamed on the row before it.
3. The tarball row's own limit is left alone. The CTO withdrew that edit: it could not guarantee what it was for.
4. Cut: a separate failure line in the script, a tool check, two acceptance criteria that repeated others.

## Overview

> **Result, 2026-12-26.** The text below was written before the work. Run 51963071206 (commit A) named `hook-hung-watchdog` and ended rc 137, and the script survived to report it. Run 51963704815 (commit B) passed all 27 rows, the two real-GitHub rows included. Review then added a second outer `timeout` (ruling B-r) and made the harness itself refuse a missing row, so row 5 of the mutation matrix now fails in the harness and not only in AC2's count.

The `session-rows` job of `egress-chain-measure.yml` has not finished since 2026-12-21. It does not hang on a slow row. Its test stub no longer matches the function it replaces, so no egress chain starts. The cleanup of one row then sends SIGKILL to process id 0, which means "my whole process group".

The fix has two commits:

- **Commit A** makes the job able to report: a deadline that also isolates the harness, and a line when each row starts. Its red run is the evidence that names the row.
- **Commit B** fixes the stub so the type checker protects it, and makes the harness refuse to signal a process it did not find.

This is PR 1 of 2. PR 2 is #14436 (iron-proxy re-pin and alert routing) and is not touched here. `FLAG_CREDENTIAL_BROKER` stays off. Closes #14571. Ref #11637, Ref #13946.

## Research Insights

**Cause (measured).**

- #14324 (`79278ccd33`, merged 2026-12-21) changed `io.mint(installationId, {…})` to `io.mint("customer", installationId, {…})` in `apps/web-platform/server/egress-chain.ts`. The stub in `startChain()` of `session-rows.ts` still takes `(_id, opts)`, so `opts` is a number and the stub throws. The chain reports `mint-failed`. The stub is cast `as never`, so `tsc` saw nothing.
- With no chain, `hookPid` is 0. `ROWS["hook-hung-watchdog"]` returns early, and its `finally` runs `process.kill(0, "SIGKILL")`.
- Local reproduction, unmodified HEAD, node:24-trixie with the pinned injector: `chain-live` reports `the main chain did not start: mint-failed`, `hook-hung-watchdog` never prints a verdict, the container exits 137, and a stand-in parent that started the step's bash as a plain child dies too.
- With only the stub's parameter list corrected, every row passes, except the two real-GitHub rows, which had no token and were not run. `bwrap-chain-dir` needs CAP_SYS_ADMIN in the container.

**Not measured.** That the GitHub runner's own processes are in that process group on ubuntu-24.04. The evidence points that way:

- In jobs 156644489727 and 160631285155 the step is still `in_progress` and the post steps `pending` when the job ends, and the log API answers 404.
- The runner starts steps with .NET `Process` and never creates a process group or session (`actions/runner`, `src/Runner.Sdk/ProcessInvoker.cs`). A step's shell therefore inherits the runner's group.
- actions/runner#4775 (open, one reporter, macOS runners) describes the same layout and the same result: lost logs, and step timeouts that never fire.

The runner enforces a step's `timeout-minutes` from inside its worker (`src/Runner.Worker/StepsRunner.cs`), so that limit dies with the worker. The step limit is a backstop only; the `timeout` wrapper is the containment. Commit A's run tests this. Until then, and in the PR text, say "the group kill reached the runner's side".

**Isolation (measured in a scratch script, coreutils `timeout` without `--foreground`).** `timeout` puts its command in a process group of its own. `kill -KILL 0` inside it leaves the calling script alive, which reads rc 137. A plain deadline reads rc 124. A child that ignores TERM also reads rc 137, after the 10 s grace.

**Type check (measured with scratch files against the real `spawnEgressChain`).** With the cast and the hand-written parameter types removed, an inline `mint: async (_kind, _installationId, opts) => …` returning `permissions: opts.permissions` compiles. The old two-parameter shape fails with TS2339. `ci.yml` job `test-webplat` runs `tsc --noEmit` over `**/*.ts`, and it feeds the required check `test`.

**Baseline.** The last green job (154473579609, run 50101270664, 2026-12-17) holds 27 `SESSION_ROW row=… verdict=pass` lines and no other verdict. The step took 69 s, so the 480 s deadline is about seven times a healthy run.

**Readers of the edited files.**

- `iron-proxy-image-pin.test.ts` parses the workflow, needs an `iron-proxy` token to stay in `measure.test.sh`, and forbids one in `session-rows.ts`.
- `ci-buildx-mirror-pin.test.sh` row 23 copies the workflow.
- `.github/scripts/test/test-apt-install-retry.sh` W5 sums step ceilings against the job ceiling: 720 + 690 + 180 = 1590 s, under 1800 s. This is why the job limit stays at 30 minutes and the step limit must not pass 15.
- Nothing parses `SESSION_ROW` lines or the `row=session-rows` line.

**Precedent.** `memory-peak-container.mjs` already checks `hookPid > 0` before its kill. `scripts/sweep-followthroughs.sh` and others use `timeout -k`. The learning `2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md` records the same class: a group signal is only safe from a process that leads its own group.

**Premise corrected.** The issue reads the failure as a hang caused on `main` or outside the repository. It is a self-kill caused by a change that is now on `main`. The workflow did run, red, on #14324's own branch (run 50762260989). It is not a required check, so nothing stopped the merge.

**Property List.**

1. A run that dies or stalls still ends with a readable log that names the row.
2. A change to the `mint` signature that the harness does not follow fails a required check.
3. No pid-0 signal from the harness can reach a process outside it.
4. The production chain is proven end to end again by a green run.

**Cut List.**

- Per-row in-process deadline: property 1, covered by the outer deadline plus start lines (CTO ruling B).
- Lower inner limit for the tarball row: no guarantee gained (CTO ruling B, revised).
- New vitest over the harness text: property 2, covered by `tsc` in the required `test` check (CTO ruling A).
- `server/github-app.ts` in `paths:`: property 2, same cover (CTO ruling C).
- Print of the runner's process groups: no property (CTO ruling D).
- Fail-fast when the main chain does not start: each row already reports `the main chain did not start: <stage>`, in milliseconds.

## Hypotheses

The plan skill's network checklist fires on the word "timeout". The layers, with evidence:

- **L3 firewall:** not involved. The failing path uses loopback only.
- **L3 DNS and routing:** verified working. Checkout, `npm ci` and the cache restore succeeded in jobs 156644489727 and 160631285155.
- **L7 TLS:** not reached. `chain-live` stops at `mint-failed`.
- **L7 application:** the stub's signature, confirmed by the local reproduction.

## Files to Edit

- `.github/workflows/egress-chain-measure.yml`: step limit, failure text, two `paths:` entries.
- `apps/web-platform/test/infra/egress-chain/measure.test.sh`: deadline and isolation around the session harness, elapsed seconds.
- `apps/web-platform/test/infra/egress-chain/session-rows.ts`: start line, typed stub, one checked signal helper.

## Files to Create

None.

## Implementation Phases

### Phase 1: commit A, make the job report

1. `session-rows.ts`, `main()`: print `SESSION_ROW_START row=<id>` as the first statement of the loop body, before `endChain(main)` and `startChain`. Add the line to the file header.
2. `measure.test.sh`, session branch: run the harness as `timeout -k 10 480 env -i … tsx …`, keeping the `|| rc=$?` form. No `--foreground`: the separate process group is the point, and the comment says so.
3. `measure.test.sh`: measure the seconds around that command only, and add `seconds=<n>` to the existing `EGRESS_CHAIN_MEASURE row=session-rows rc=…` line. An rc of 137 well before 480 s is a SIGKILL; 124, or 137 near 490 s, is the deadline.
4. Workflow step "Session rows (the production chain, end to end)": add `timeout-minutes: 12`. Keep the prefix `EGRESS_CHAIN_MEASURE_FAIL row=session-rows rc=${rc}:` and replace the text after it with: `a SESSION_ROW with verdict fail or error names a failed row; a SESSION_ROW_START with no SESSION_ROW after it names the row that did not finish; the JSON, if written, has the detail`.
5. Leave the stub and the kill as they are. Commit, push, and wait for the run to **complete** before pushing anything else: `cancel-superseded-pr-runs.yml` cancels runs of an old head.
6. Expected: red within a few minutes, a readable log, rc 137 after seconds, `hook-hung-watchdog` started with no verdict. Record the run id and that line in the PR body. If the job goes silent again, the isolation premise is wrong: stop and re-diagnose before commit B.

### Phase 2: commit B, fix the cause

1. RED: remove `as never` and the parameter annotations from the `mint` stub, and run `./node_modules/.bin/tsc --noEmit` in `apps/web-platform`. It must fail on `session-rows.ts`. Quote the output in the PR body.
2. GREEN: `mint: async (_kind, _installationId, opts) => ({ …, permissions: opts.permissions })`. A short comment says the stub is checked against the real type and must stay uncast.
3. Add `signalPid(pid, signal)`: throw unless `pid` is an integer above 1, then `process.kill`. Use it at the three `process.kill(c.hookPid, …)` sites. The `finally` of `hook-hung-watchdog` keeps its `try`/`catch`; widen its comment to "already gone, or never started". The row has already reported `error` in that case.
4. Comments and error text must not contain the strings `as never` or `process.kill(`. AC3 and AC4 count them.
5. Workflow `paths:`: add `apps/web-platform/server/approval/canonical.ts` and `apps/web-platform/server/approval/tools.ts`. The rows compute the vend hash with both.
6. Push and read the run.

### Phase 3: prove it

1. All 27 rows of `ORDER` report `verdict=pass` on the branch head. `skipped` is not a pass, and the two real-GitHub rows count.
2. If another row fails, fix harness drift here. A production regression is a finding: file it, do not loosen or skip the row, and do not claim green.
3. Record both run ids in the PR body.

## Test Strategy

- **Local, bounded, no battery:** `tsc --noEmit` and `eslint` on the harness file, `bash -n` on the script, `bash scripts/lint-workflows.sh .github/workflows/egress-chain-measure.yml` (read its output, it exits 0 on findings), `vitest run test/infra/iron-proxy-image-pin.test.ts`, `bash .github/scripts/test/test-apt-install-retry.sh`, and the suites `bash scripts/workflow-consumer-suites.sh --base origin/main` selects.
- **CI:** the `session-rows` job is the end-to-end proof. The required `test` check carries the type check.
- **Reading the log:** `gh api` refuses job logs with colour codes unless it gets `--allow-escape-sequences`. Without it the output is empty, which looks like a missing log.
- No new test file. The type checker is the regression guard for the cause.

## Guard Contract

### Guard 1 — pid-0 containment

**Property.** No pid-0 signal from the session harness reaches a process outside the harness.

**Assembly.** Two independent chokepoints. In `session-rows.ts`, `signalPid` is the only place that calls Node's kill with a looked-up pid, and it refuses 0, 1 and negative values. In `measure.test.sh`, `timeout` gives the harness a process group of its own, so a pid-0 signal from any code inside it, including child programs, stays in that group. A signal to -1 is stopped by the first chokepoint only. The production code's own group kill targets the hook's detached group and already requires a positive id.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Harness sends SIGKILL to pid 0 with the `timeout` wrapper present (this is commit A) | RED: rc 137, the script survives and the log names the row |
| 2 | Same, with the `timeout` wrapper removed | RED: the calling script dies with the harness (the original defect, reproduced locally) |
| 3 | `signalPid` is given 0, 1 or -1 | RED: it throws, nothing is signalled, the row reports `error` |
| 4 | A second raw kill call is added next to `signalPid` | RED: the count in AC4 is no longer 1 |
| 5 | Suite edit: a row removed from `ORDER` | RED: AC2 counts fewer than 27 passes |
| 6 | Must PASS: `signalPid` with a live pid and SIGSTOP instead of SIGKILL | PASS: `hook-hung-watchdog` ends with stage `probe-timeout` |

**Anchor.** The green run on the branch head is outside the commit: no edit to the files produces it without the chain starting.

## Observability

```yaml
liveness_signal:
  what: "the session-rows job of the Egress chain measure workflow, one SESSION_ROW verdict line per row"
  cadence: "per pull request that touches a listed path, and on dispatch"
  alert_target: "the pull request's check list; not a required check, alert routing is #14436"
  configured_in: ".github/workflows/egress-chain-measure.yml"
error_reporting:
  destination: "GitHub Actions annotation and job log; no Sentry, this code never ships"
  fail_loud: "EGRESS_CHAIN_MEASURE_FAIL row=session-rows rc=<n>"
failure_modes:
  - mode: "a row stalls"
    detection: "SESSION_ROW_START with no verdict after it, rc 124"
    alert_route: "red check on the pull request"
  - mode: "the harness is killed"
    detection: "rc 137 with seconds well below 480"
    alert_route: "red check on the pull request"
  - mode: "a chain does not start"
    detection: "verdict=error with the chain's stage"
    alert_route: "red check on the pull request"
logs:
  where: "the job log and the step's results JSON"
  retention: "GitHub Actions default for the repository"
discoverability_test:
  command: curl -sS https://api.github.com/repos/jikig-ai/soleur/actions/workflows/egress-chain-measure.yml/runs?branch=feat-one-shot-14571-session-rows-hang
  expected_output: "success"
```

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled on four forks on 2026-12-26 and revised one the same day. The rulings are in `knowledge-base/project/specs/feat-one-shot-14571-session-rows-hang/decision-challenges.md`. No other domain is affected: the change is one CI workflow and its test harness.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The credential broker is off for everyone, and no production file changes. The cost is a false green, or no end-to-end proof, before the broker is turned on for Jikigai's own workspaces.
- **If this leaks, the user's workflow is exposed via:** the job log. The harness handles random decoys and the job's own read-only `GITHUB_TOKEN`, which the workflow masks. The new output is row ids, seconds and an exit code.
- **Brand-survival threshold:** none
- `threshold: none, reason: the diff changes one CI workflow and two test-only files, and no shipped code reads them.`

## Risks

- **The two real-GitHub rows are untested.** Every other row passed locally with the corrected stub. `approval/canonical.ts`, `agent-runner-sandbox-config.ts` and `infra/sandbox-canary-argv.json` changed while the job was dark.
- **One stalled row costs the rows after it and the results JSON.** Accepted by the CTO. If a real run is ever ended at 480 s inside a real-GitHub row, write the JSON after each row instead of tuning limits.
- **The deadline does not kill a live hook.** The hook leads its own group. This is harmless on a throwaway runner; locally a process can be left behind.
- **The type check has limits.** It catches a `mint` change that the stub's body or return value contradicts. A change that keeps the types compatible, or another runtime break, still shows only in this non-required job.
- **What the merge does.** `apps/web-platform/**` matches `web-platform-release.yml`, so the merge starts the normal release with unchanged production code. That is the merge itself; no other production write is planned.

## Open Code-Review Overlap

None.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "First give the step \"Session rows (the production chain, end to end)\" its own shorter timeout and per-row output so the hanging row is named." | Phase 1 | mapped |
| 2 | "Then fix the cause; a longer limit or a skipped row is not a fix." | Phase 2, Phase 3 item 2 | mapped |
| 3 | "Prove the fix with a green session-rows run on the branch." | Phase 3, AC2 | mapped |
| 4 | "FLAG_CREDENTIAL_BROKER stays off everywhere." | AC5: no file in the diff reads or sets it | mapped |
| 5 | "use Ref, never Closes, for those two" | Overview, AC6 | mapped |
| 6 | "compare the dependency versions between the two runs above" [issue #14571] | Research Insights, cause: the lockfile did not change between the runs, one server file did | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Workflow: step limit and failure text | asks 1 | asked |
| `measure.test.sh`: deadline, isolation, seconds | "run the harness in its own session/process group so that a group kill can never take the runner" | asked |
| `session-rows.ts`: start line | asks 1 | asked |
| `session-rows.ts`: typed stub and `signalPid` | "fix the stub (typed against the real `mint` type, no `as never`), and guard every pid signal" | asked |
| Workflow: two `paths:` entries | — | inferred — justification: the harness executes both files and one changed by 181 lines while the job was dark; without the entries such a change does not start the job (CTO ruling C) |

### Split Assessment

- Subsystems touched: 2 — `.github`, `apps/web-platform`
- Planned files: 3 | Estimated changed lines: 50
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] **AC1.** Commit A's `session-rows` run ends red with a readable log. The last line matching `SESSION_ROW_START row=` names a row that has no verdict. The run id is in the PR body.
- [ ] **AC2.** On the final head the `session-rows` job is green, and its log holds 27 lines matching `SESSION_ROW row=.* verdict=pass` and none with another verdict. The run id is in the PR body.
- [x] **AC3.** `session-rows.ts` holds no `as never`, and `tsc --noEmit` passes in `apps/web-platform`. The failing output from Phase 2 step 1 is quoted in the PR body.
- [x] **AC4.** `grep -c 'process\.kill(' apps/web-platform/test/infra/egress-chain/session-rows.ts` prints 1.
- [ ] **AC5.** The PR changes only the three files above plus files under `knowledge-base/`.
- [x] **AC6.** The PR body has `Closes #14571`, `Ref #11637` and `Ref #13946`, and no closing keyword for the last two.

## Sharp Edges

- Do not push commit B while commit A's run is in progress.
- Do not add an `iron-proxy` token to `session-rows.ts`; Guard 3 of `iron-proxy-image-pin.test.ts` fails on it.
- Do not put `SESSION_ROW_START row=` or `SESSION_ROW row=` in the workflow's failure text. Actions echoes the script, and AC1 and AC2 count those strings.
