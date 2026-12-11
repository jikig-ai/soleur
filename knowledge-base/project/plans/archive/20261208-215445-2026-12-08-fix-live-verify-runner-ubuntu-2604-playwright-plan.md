---
title: "fix(ci): pin the live-verify job to ubuntu-24.04 so Playwright can install chromium, and raise semgrep's soft stack limit in the review scan gate"
date: 2026-12-08
slug: fix-live-verify-runner-ubuntu-2604-playwright
branch: feat-one-shot-live-verify-runner-13706
issue: 13706
closes: []
refs: [13706, 10082, 11637]
type: bug
lane: single-domain
domain: engineering
priority: p1
brand_survival_threshold: none
---

# fix(ci): pin the live-verify job to ubuntu-24.04 so Playwright can install chromium, and raise semgrep's soft stack limit in the review scan gate

Spec lacks valid lane: (no spec.md for this branch) -- defaulted per pipeline to `single-domain`
because every change is engineering-only (CI config, a test, a probe, a local review script);
no other domain was found relevant in Phase 2.5.

PR body references: `Ref #13706`, `Ref #10082`, `Ref #11637`. Never `Closes`: #13706 closes through
its follow-through probe once a triggering deploy records `RESULT: PASS` (its own re-evaluate
condition), and #10082 asks for a full required scan with nonzero scanned membership, which a
`soleur:review` run on this PR produces (AC-11) but which the operator confirms on the issue.

## Enhancement Summary

**Deepened on:** 2026-12-08 (after plan review; CTO rulings Q1-Q11 in `knowledge-base/project/specs/feat-one-shot-live-verify-runner-13706/decision-challenges.md`)
**Sections enhanced:** 9 (Technical Considerations, Files to Edit, Implementation Phases 3-5, Observability, Guard Contract 1 and 2, Test Scenarios, Acceptance Criteria, Sharp Edges, Research Insights)
**Agents used:** plan-review panel (DHH, Kieran, code-simplicity, CTO devex lens), CTO rulings Q7-Q11, scoped advisor consult, verify-the-negative/self-audit sweep, learnings-researcher, test-design-reviewer; live `gh api` measurements.

### Key Improvements

1. The follow-through probe exits only 0 or 2 (CTO Q9): an exit 1 from a sliding-window one-time-event probe would falsely reopen the closed tracker (#8296 rule), and a pinned install failure is already alerted by the red release run and Sentry.
2. The probe selects runs by the live-verify job's runner label and reads only the harness step's log through a timestamp-anchored `RESULT:` regex, so echoed step source (measured in the failing run's log) can never count as a PASS.
3. Guard 1 uses a closed runner allowlist tied to a lockfile-version tripwire and an `e2e` container-tag lockstep check, assembled from repo-root workflows only, with `git archive` fixtures that prove each mutation was scanned.
4. The #10082 stack raise is scoped to one subshell with redirects on the `exec`, prints a diagnostic only when something is wrong, and its arms are host-limit aware (finite hard limits, macOS).

### New Considerations Discovered

- `gh api .../actions/jobs/<id>/steps/<n>/logs` returns 404 for a skipped step (measured: step 10 of job 147226249751) and the step's log for a step that ran (step 11), so "skip jobs whose harness step was skipped" is required, not an optimization.
- 50 deploy-arm runs span only ~2.5 days; the probe scans 100 (~6 days).
- `deploy-docs.yml` also runs a v1.60.0 Playwright image, so the container lockstep check is scoped to the `ci.yml` `e2e` job by name.
- A shell comment inside a `run: |` block reaches the scan text (YAML comments do not), so the run text is comment-filtered before matching.

## Overview

The post-deploy `live-verify` job in `.github/workflows/web-platform-release.yml` floats on the
`ubuntu-latest` runner label, which GitHub now resolves to ubuntu-26.04. The Playwright version
the web-platform lockfile pins (1.58.2) has no chromium build for that OS, so the browser install
step fails, the harness step is skipped, and the emit step records
`CANT-RUN:no-result-line:outcome=skipped` with `BLOCK=1`. Every release whose diff touches a
live-verify trigger path therefore goes red having verified nothing (first seen on run
47928496359, the deploy of PR #13692).

This plan pins that one job to `ubuntu-24.04` (the repo's prevailing runner pin, and an OS that
Playwright 1.58.2 supports), adds a cross-workflow guard so a host Playwright install can never
again ride a floating label, refreshes the comments and ADR-064 sentence that the change falsifies,
and enrolls a follow-through probe that closes #13706 when a triggering deploy records
`RESULT: PASS`. In the same PR it folds in #10082: the review scan gate raises semgrep's soft stack
limit (soft only, scoped to the semgrep calls) so semgrep-core stops segfaulting on hosts whose
default soft limit is 16384 KB.

## Research Reconciliation — Brief vs. Codebase

| Brief / issue claim | Reality (measured 2026-12-08) | Plan response |
|---|---|---|
| #13706: "run it in the `mcr.microsoft.com/playwright:<version>-noble` container the e2e job already uses" | The `e2e` job in `.github/workflows/ci.yml` uses `mcr.microsoft.com/playwright:v1.58.2-jammy@sha256:4698a737...` on `runs-on: ubuntu-24.04`, i.e. jammy, not noble. | Container option evaluated with the correct image; rejected by CTO ruling Q1 (gh, jq and the Doppler CLI would have to be installed inside it). |
| Brief: "32768 KB was measured to be enough" for #10082 (also the 2026-12-08 learning's review-seat row) | Does not reproduce. Same host, semgrep 1.188.0, one `pattern: eval(...)` rule, empty `.ts` file, soft limit set with `ulimit -S -s N`, hard limit unlimited: N = 8192, 16384, 32768, 65536, 262144, 1048576, 4194304 all give rc 2 `semgrep-core exited with -11` (8192 and 32768 repeated twice, deterministic); only `unlimited` gives rc 0 (twice). The CTO agent re-measured 65536 and 1048576 independently with the same result. | Raise the soft limit to `unlimited` (fallback: the hard limit), never a bounded value (CTO ruling Q4, revised). Correct the learning with a dated note (rows kept). Why a finite value fails at any size is **unverified**. |
| #10082 comment: `ulimit -s unlimited ...` | In bash a bare `ulimit -s N` sets BOTH the soft and the hard limit (measured: after `ulimit -s 32768`, hard = 32768 and a later raise fails with "Operation not permitted"). | Use `ulimit -S -s` only. |
| #10082 comment: "record the limit in the receipt" | The receipt line is asserted byte-for-byte in about 53 places in `plugins/soleur/skills/review/test/review-scan-gate.test.sh` and quoted by `soleur:engineering:review:semgrep-sast`. | No receipt change; one stderr diagnostic line (CTO ruling Q4). |
| CTO Q2: "register the new suite in `scripts/test-all.sh`" | `scripts/test-all.sh` `SUITE_GLOBS` already contains `'plugins/soleur/test/*.test.sh'`, so a new suite there auto-registers; `scripts/lint-orphan-test-suites.sh` (ci.yml) checks it. Suites under `scripts/followthroughs/` are NOT globbed and need an explicit `run_suite` line. | No `test-all.sh` edit for the guard suite; one explicit `run_suite` line for the follow-through probe's test. |
| Precedent PASS predicate in `scripts/watch-live-verify-pass.sh`: `grep -m1 -oE 'RESULT: (PASS\|FAIL\|CANT-RUN...)'` over the job log | `gh run view --job <id> --log` echoes every step's script source. Run 47928496359's live-verify log contains the echoed emit-step line `"RESULT: PASS"*) RESULT="PASS"; LEVEL="info" ;;` (ANSI-prefixed) and the harness step's literal `RESULT: CANT-RUN:no-result-line:exit=${rc}`, both before any run.ts output. An unanchored `-m1` grep can therefore return echoed source instead of the real verdict. | The probe matches only log lines whose message, immediately after the timestamp, starts with `RESULT:` plus a space (Guard 2 row G8). The watcher shares the defect but is self-disabled (issue 5463 CLOSED); disposition in decision-challenges.md Q8. |
| A time floor is needed to exclude pre-change runs | The Actions REST jobs endpoint exposes the runner `labels` per job: run 47928496359's live-verify job reads `"labels":["ubuntu-latest"]` (measured). | The probe selects runs by the live-verify job's labels (pinned label), not by a timestamp (decision-challenges.md Q8). |
| #13706: "Playwright does not support chromium on ubuntu26.04-x64" with 1.58.2 | Confirmed: the cached `playwright-core@1.58.2` platform list holds ubuntu20.04/22.04/24.04 only; 1.62.0-alpha, 1.64.0, 1.65.1 add ubuntu26.04 (review correction: 1.61.0 is already the first stable release that does; 1.60.0 does not). Run 47928496359's step sequence: install `failure`, harness `skipped`, emit `success`, enforce `failure`. | Pin to 24.04 now; the bump is a tracked follow-up (CTO Q1). |

## Research Insights

**Premise Validation (Phase 0.6).** #13706 is OPEN; its only open referencing PR is this branch's
draft #13738. #10082 is OPEN; the only open PR naming it is #9051 (draft, last updated
2026-11-18), which says `Ref #10082` and touches neither `review-scan-gate.sh` nor the release
workflow (file list checked), so there is no collision. #11637 is the epic reference only. Cited
paths all exist on this branch: the `live-verify:` job (`.github/workflows/web-platform-release.yml`,
job header comment "BLOCKING live-verify gate (#5463"), `apps/web-platform/scripts/live-verify/trigger-paths.txt`,
`plugins/soleur/skills/review/scripts/review-scan-gate.sh`. One stale premise: the brief's
"32768 KB is enough" (see Reconciliation). A second: the issue's "noble" container tag (it is jammy).

**Live measurements (deepen pass, 2026-12-08).**

```text
$ gh api repos/jikig-ai/soleur/actions/jobs/147226249751 --jq '{labels, steps:[.steps[]|{number,name,conclusion}]}'
labels ["ubuntu-latest"]; step 8 "Install Playwright chromium (+ OS deps)" failure;
step 10 "Run live-verify harness (verdict enforced by the Enforce step)" skipped; step 11 "Emit result to Sentry + compute block signal" success
$ gh api --allow-escape-sequences repos/jikig-ai/soleur/actions/jobs/147226249751/steps/10/logs
{"message":"Not Found", ... "status":"404"}
$ gh api --allow-escape-sequences repos/jikig-ai/soleur/actions/jobs/147226249751/steps/11/logs | grep RESULT | head -2
2026-12-08T05:10:21.3033138Z ESC[36;1m  RESULT="CANT-RUN:setup-failed"; LEVEL="error"ESC[0m
2026-12-08T05:10:21.3033491Z ESC[36;1m  MSG="RESULT: ${RESULT} (job setup failed before the trigger gate)"ESC[0m
$ gh run list --workflow web-platform-release.yml --event workflow_run --limit 50 --json createdAt -q '[.[0].createdAt, .[-1].createdAt, length]'
["2026-12-08T15:02:04Z","2026-12-06T01:42:37Z",50]
```

The echoed source lines carry `ESC[36;1m` plus indentation between the timestamp and the text, so `^[0-9TZ:.-]+ RESULT:` cannot match them; a real harness line (`<ts> RESULT: PASS`) does.

**Property List (Phase 0.6b).**

- P1. On a release whose diff matches a live-verify trigger path, the job installs chromium and the harness emits its own `RESULT:` line.
- P2. The job's runner OS changes only by an explicit commit, never because GitHub moved a floating label.
- P3. No workflow job installs Playwright browsers on a runner OS the lockfile's Playwright cannot serve, today or later (a floating label, or a literal pin to an unsupported release).
- P4. #13706 closes only when a deploy-arm release after this change records `RESULT: PASS`.
- P5. Comments and ADR text describing the live-verify runner are true after the change.
- P6. The review scan gate's semgrep run does not segfault on a host whose soft stack limit is 16384 KB and whose hard limit allows a raise.
- P7. The raise touches only the semgrep processes, never lowers a limit, and never changes the receipt contract.

**Cut List (Phase 0.6b).**

- Container option (`mcr.microsoft.com/playwright` image for live-verify) -> P1/P2 -> already bought by a one-line `runs-on` pin; the container also needs gh/jq/Doppler installed inside it (CTO Q1).
- `@playwright/test` bump -> P1 -> the pin buys P1 without moving the e2e container digest; the bump becomes a tracked follow-up (CTO Q1).
- New emit-step reason for a failed install -> no property in the list; the existing fail-closed `no-result-line` is correct (CTO Q6).
- Receipt field for the applied stack limit -> no property (diagnostic only); a stderr line covers diagnosis (CTO Q4).
- Reusing `scripts/watch-live-verify-pass.sh` as the closure probe -> it is hard-wired to issue 5463 (CLOSED, self-disabled) and records rather than exits 0/1/2 per the sweeper contract; its PASS predicate (`RESULT:` line from the live-verify job log, never the harness step's conclusion) is reused with a timestamp anchor, because its unanchored form matches echoed step source (Reconciliation). The watcher itself is left for one cleanup issue (CTO Q8).

**Value-proposition measurement (Phase 0.6c).** Not a cost/performance plan; skipped.

**Relevant files.**

- `.github/workflows/web-platform-release.yml` — job `live-verify:` (`runs-on: ubuntu-latest`), header comment ("host-isolated ubuntu-latest runner"), step "Install Playwright chromium (+ OS deps)" and its comment ("the OS shared libs ubuntu-latest lacks", "the bundled chromium that ubuntu-latest installs cleanly"), emit step "Emit result to Sentry + compute block signal" (unchanged).
- `.github/workflows/ci.yml` — line-2 precedent: "Runner pinned to ubuntu-24.04 until the uutils-on-ubuntu-26.04 test failures are fixed (un-pin tracker #12790)". `e2e` job: `runs-on: ubuntu-24.04` + jammy container, lockstep comment.
- `apps/web-platform/scripts/live-verify/run.ts` — comments on `browserChannel`/`browserPath` ("Unset on ubuntu-latest CI"), `buildLaunchOptions` docblock ("ubuntu-latest CI keeps using the bundled chromium"), Wayland args comment ("so ubuntu-latest — which has no X server"). The file is under trigger path `^apps/web-platform/scripts/live-verify/`.
- `apps/web-platform/test/live-verify/cookie-injection.test.ts` — comment "(ubuntu-latest headless bundled chromium has no X server ...)".
- `knowledge-base/engineering/architecture/decisions/ADR-064-live-production-verification-harness.md` — section "Runner browser + cookie shape (#5485)" ("unset on ubuntu-latest CI, where the bundled chromium installs cleanly"); amendments are `## Amendment <date> — <title>` headings (2026-06-17, 2026-10-18).
- `plugins/soleur/skills/review/scripts/review-scan-gate.sh` — semgrep retry loop (`while [ "$attempt" -lt 2 ]`): attempt 1 bare, attempt 2 `EIO_BACKEND=posix ... -j 1`; `refuse semgrep-status` when rc is not 0/1. Other spawns in the process (shellcheck under `timeout`, python3, sleep helpers) must not inherit the raise.
- `plugins/soleur/skills/review/test/review-scan-gate.test.sh` — `write_semgrep()` writes a `#!/bin/sh` stub that appends `$*` to `$arm/semgrep.args`; arms run the SUT under `env -i PATH="$arm/bin" ...`. `ulimit` is a builtin, so the PATH stub dir does not affect it.
- `scripts/watch-live-verify-pass.sh` — PASS predicate to copy: live-verify job via `gh run view <id> --json jobs`, `grep -m1 -oE 'RESULT: (PASS|FAIL|CANT-RUN[^[:space:]]*)'` over `gh run view --job <jobid> --log`, unanchored (log lines are timestamp-prefixed), `--event workflow_run` filter.
- `knowledge-base/engineering/operations/runbooks/followthrough-convention.md` — exit 0/1/2 contract, `secrets=GH_TOKEN` mandatory for gh probes, directive at column 0 outside fences, `script=` resolved under the MAIN checkout at filing time, derive floors from the commit that added the probe (#10552).
- `scripts/lint-followthrough-varq-ban.sh` — bans `: "${VAR:?}"` on probe lines; rule 3 checks repo-relative literals in `scripts/followthroughs/` against `git ls-files`.
- `scripts/test-all.sh` — `SUITE_GLOBS`; explicit `run_suite "scripts/<name>" bash scripts/followthroughs/<name>.test.sh` lines for follow-through suites.

**Census (verified).** `git grep -nE 'playwright(@[^ ]+)? install'` outside docs: the only workflow step installing Playwright browsers on a bare host is live-verify's. `apps/web-platform/Dockerfile` installs its own pinned Playwright into the prod image (not a runner). `deploy-docs.yml` (on `ubuntu-latest`) and ci.yml `critical-css-gate`/`e2e` run inside Playwright containers, so the host OS does not reach their browser. Nested workflow `apps/web-platform/.github/workflows/constraint-gates.yml` and composite actions under `.github/actions/` contain no Playwright reference. Runner labels: 157 `runs-on: ubuntu-24.04` vs 96 `runs-on: ubuntu-latest` in `.github/workflows/`.

**Institutional learnings applied.**

- `knowledge-base/project/learnings/2026-12-08-three-of-pr3a-ship-blockers-already-had-answers-on-file.md` §3-§4 — the source of both issues; its 32768 row is the claim corrected here.
- `knowledge-base/project/learnings/2026-03-20-playwright-shared-cache-version-coupling.md` and `best-practices/2026-05-12-ci-playwright-container-replaces-cache-and-install-deps.md` — browser revision lookup is exact; a Playwright bump moves the container digest in lockstep (why the bump is its own PR).
- `knowledge-base/project/learnings/workflow-issues/2026-10-16-three-agents-misstated-the-live-verify-gate-state-and-one-report-never-arrived.md` — re-derive gate state from the workflow file, not from prose.
- `knowledge-base/project/learnings/workflow-issues/2026-09-18-the-release-run-was-green-and-production-was-still-serving-the-previous-build.md` — post-merge verification reads the served SHA, not the run colour.
- `knowledge-base/project/learnings/workflow-issues/2026-11-30-review-scan-gate-refuses-when-one-custom-rule-fails-to-parse.md` — semgrep rc 2 has several causes; the stub must assert which branch fires.
- `knowledge-base/project/learnings/workflow-issues/orchestrator-scan-receipt-is-the-clean-claim-Review-20261110.md` — the receipt is the contract; do not change its shape for a diagnostic.

**Functional overlap (Phase 1.5b).** No community skill or agent duplicates this fix (three registries searched, report-only, nothing installed). Community discovery (1.5): no uncovered stack. External research (1.6): skipped — strong local evidence (cached playwright-core platform lists, direct semgrep measurement); no security/payments/external-API surface.

**CLAUDE.md / AGENTS.md conventions.** `cq-write-failing-tests-before` (guard suite and stub arms written RED first); `hr-technical-fork-is-not-an-operator-question` (all six forks ruled by the CTO agent, recorded in `knowledge-base/project/specs/feat-one-shot-live-verify-runner-13706/decision-challenges.md`); `wg-use-closes-n-in-pr-body-not-title-to` (Ref only); `hr-never-run-commands-with-unbounded-output` (probe uses `grep -m1` over the job log); the brief's constraints: never spell the registry proxy image's product name (write `<proxy>`), `docs/legal/**` untouched, no "Your agent never receives your token" copy.

## Problem Statement

`ubuntu-latest` moved to ubuntu-26.04 under a job whose Playwright cannot run there. The gate is
designed to fail closed on a triggered run that produced no result, so it does: every triggering
release is red, and the realtime / WebSocket / session-auth regression class the gate exists for
is unverified in production until this lands. Non-triggering releases stay green only because the
harness is skipped. Separately, the review skill's required SAST gate refuses on hosts whose soft
stack limit is 16384 KB because semgrep-core segfaults, which blocks local reviews (including this
PR's own).

## Proposed Solution

1. **Pin** `live-verify` to `runs-on: ubuntu-24.04`, with a comment naming why and when to undo it (CTO Q1): undo when the lockfile Playwright (moved in lockstep with the ci.yml `e2e` container tag and digest) supports `ubuntu26.04-x64` AND GitHub has announced retirement of the ubuntu-24.04 image. File one tracking issue "bump Playwright and move live-verify to ubuntu-26.04".
2. **Guard** every host Playwright install with a new suite: closed runner allowlist `{ubuntu-22.04, ubuntu-24.04}` tied to the lockfile's Playwright 1.58.2 (CTO Q2, Q7).
3. **Refresh** the falsified prose: workflow comments, `run.ts` comments, the cookie-injection test comment, ADR-064 (dated amendment + one clause fix) (CTO Q5). Editing `run.ts` also makes this PR's own release a triggering run of the fixed job (CTO Q3).
4. **Enroll** a follow-through probe that closes #13706 once a pinned (`labels == ["ubuntu-24.04"]`) live-verify job logs a real `RESULT: PASS`; it exits only 0 or 2, since a pinned install failure is already alerted by the red release run and Sentry (CTO Q3, Q8, Q9). File one cleanup issue for the retired `watch-live-verify-pass.sh` watcher (CTO Q8).
5. **Fold in #10082** as a separate commit: raise the soft stack limit to unlimited (fallback: the hard limit) in a subshell around both semgrep attempts only; one stderr diagnostic line printed only on a non-0/1 semgrep exit or a still-finite soft limit (CTO Q11); no receipt change; correct the 2026-12-08 learning (CTO Q4, revised).

Not changed: the emit-step classification (CTO Q6), the trigger-path list, the e2e container,
any Playwright version.

## Technical Considerations

- **workflow_run reads the default-branch workflow file.** The deploy arm fires on CI completion for `main` and runs the workflow definition from `main`, so the pin governs the release of this PR's own merge SHA. live-verify's `if:` requires `github.event_name == 'workflow_run'`; a `workflow_dispatch` cannot exercise it.
- **This PR's own release will trigger live-verify** (`run.ts` is under `^apps/web-platform/scripts/live-verify/`). If the harness then FAILs or CANT-RUNs for a reason unrelated to the runner (for example a stale principal), the release goes red. That is the honest signal, accepted by CTO Q3; the follow-through still closes #13706 on a later PASS.
- **`ulimit -S -s unlimited` semantics.** Soft only; succeeds when the hard limit is unlimited (this host). When the hard limit is finite the first form fails, the fallback raises soft to the hard value, and a failure of both is ignored: semgrep then runs at the inherited limit and the existing `refuse semgrep-status` stays the fail-closed outcome. The subshell boundary guarantees the gate's own shell and every non-semgrep child keep the starting limit. The cause of "any finite value segfaults" is unverified; the plan does not depend on it.
- **Test environment.** The suite's arms run under `env -i`; the stub must record `ulimit -S -s` from inside the stub process (it inherits the subshell's limit). Each limit case is driven by setting limits in a subshell before invoking the SUT (`( ulimit -S -s 16384; ... bash "$SUT" ... )`, `( ulimit -H -s 16384; ... )`), never in the test runner's own shell.
- **Probe selection, not a floor (CTO Q8).** The probe selects deploy-arm runs by evidence of the pin itself: event `workflow_run`, job named `live-verify`, job `labels == ["ubuntu-24.04"]` from `gh api repos/<repo>/actions/runs/<id>/jobs` (measured: the failing run's job reads `["ubuntu-latest"]`). No timestamp floor, so squash-merge timing and pre-pin runs cannot affect the verdict, and the probe needs no input beyond `GH_TOKEN` under the sweeper's `env -i`.
- **Sweeper exit-code actions (sharp edge #11393; CTO Q9).** Exit 0 closes #13706. Exit 2 (no pinned PASS yet, or a `TRANSIENT:` gh failure) leaves it open and retries next sweep. The probe never exits 1: it proves a one-time event through a sliding `--limit 100` window, and per `followthrough-convention.md`'s #8296 rule an exit 1 from such a probe would falsely reopen the closed tracker once the window slides; a pinned install failure is already alerted by the red release run and Sentry `gate=live-verify` level=error.
- **Probe cost.** The sweeper gives each probe 300 s (`FT_PROBE_TIMEOUT`). The probe walks runs newest first, stops at the first pinned PASS, lists jobs with `jobs?per_page=100` (checking `total_count` against the array length, `TRANSIENT:` on truncation), skips jobs whose harness step concluded `skipped`, and fetches only the harness step's log (`/actions/jobs/<id>/steps/<n>/logs --allow-escape-sequences`), never the whole job log with its apt output — the mechanics of `scripts/followthroughs/deploy-channel-first-run-log-13587.sh`. Window, measured 2026-12-08: 50 deploy-arm runs span ~2.5 days (`2026-12-06T01:42:37Z`..`2026-12-08T15:02:04Z`), 100 span ~6 days (back to `2026-12-02T21:49:58Z`); `--limit 100` keeps a PASS visible across several daily sweeps even if one sweep fails. Cost: one jobs call per run (~100), plus one step-log call only for triggering runs, well inside 300 s.
- **Rollback.** Each concern is its own commit: (a) pin + comments + ADR + guard, (b) follow-through probe + test + registration, (c) #10082 script + test + learning note. Reverting (a) restores the floating label (and the guard reddens, by design).

## Files to Edit

- `.github/workflows/web-platform-release.yml` — `live-verify:` job: `runs-on: ubuntu-latest` -> `runs-on: ubuntu-24.04` plus a comment with the undo trigger and the tracking-issue number; refresh the job-header comment ("host-isolated ubuntu-latest runner") and the install-step comment ("ubuntu-latest lacks" / "ubuntu-latest installs cleanly"). No step, `if:`, env or classification change.
- `apps/web-platform/scripts/live-verify/run.ts` — three comments only (field comment on the runner-portability overrides, `buildLaunchOptions` docblock, Wayland-args comment): "ubuntu-latest CI" -> "the live-verify CI runner (pinned ubuntu-24.04)". No code change.
- `apps/web-platform/test/live-verify/cookie-injection.test.ts` — one comment: "(ubuntu-latest headless bundled chromium ...)" -> "(the CI runner's headless bundled chromium ...)". No assertion change.
- `knowledge-base/engineering/architecture/decisions/ADR-064-live-production-verification-harness.md` — add `## Amendment 2026-12-08 — live-verify runner pinned to ubuntu-24.04 (#13706)` after the 2026-10-18 amendment (what broke, the pin, the undo trigger, the guard suite, the tracking issue); in "Runner browser + cookie shape (#5485)" change "unset on ubuntu-latest CI, where the bundled chromium installs cleanly" to "unset on the live-verify CI runner (pinned `ubuntu-24.04`, see Amendment 2026-12-08), where the bundled chromium installs cleanly". Do not edit the historical 2026-06-17 quote ("ubuntu-latest is the only place with a working browser").
- `plugins/soleur/skills/review/scripts/review-scan-gate.sh` — wrap BOTH semgrep attempts (inside the existing `while [ "$attempt" -lt 2 ]` loop) in one subshell, redirections on the `exec`, never on `( … )`, so the diagnostic never reaches `$err` (which `summary_rules` and the io_uring retry grep read):

  ```bash
  (
    ulimit -S -s unlimited 2>/dev/null || ulimit -S -s "$(ulimit -H -s)" 2>/dev/null || true
    printf '%s\n' "$(ulimit -S -s)" >"$lim"      # applied soft limit, read after the subshell
    [ "$(ulimit -S -s)" = unlimited ] || printf 'review-scan-gate: semgrep stack soft=%s hard=%s\n' "$(ulimit -S -s)" "$(ulimit -H -s)" >&2
    [ "$attempt" -eq 2 ] && EIO_BACKEND=posix exec "$(type -P semgrep)" -j 1 "${sem_args[@]}" "${scan_args[@]}" >"$out" 2>"$err"
    exec "$(type -P semgrep)" "${sem_args[@]}" "${scan_args[@]}" >"$out" 2>"$err"
  )
  sem_rc=$?
  ```

  After the subshell, when `sem_rc` is neither 0 nor 1 and the applied soft limit was `unlimited`, print `review-scan-gate: semgrep rc=<n> stack soft=<applied>` to the gate's stderr (CTO Q11: a clean run leaves stderr empty). `$lim` is a scratch file created and removed with the gate's other temp files. Match the existing attempt-2 argument shape exactly as it stands in the loop (the sketch shows the shape, not new arguments). Nothing else in the script changes; the receipt is untouched.
- `plugins/soleur/skills/review/test/review-scan-gate.test.sh` — the semgrep stub appends `ulimit -S -s` to `$arm/semgrep.limit` AFTER its `--version` early exit (`ensure-semgrep.sh` calls `semgrep --version` from the gate's own shell, which would otherwise record the starting limit); add the arms T7, T8, T8b, T10, T11 listed under Test Scenarios, each asserting an exact line count in `semgrep.limit`.
- `knowledge-base/project/learnings/2026-12-08-three-of-pr3a-ship-blockers-already-had-answers-on-file.md` — under the §3 table add a dated "Correction 2026-12-08 (#10082 fix PR)" paragraph: the 32768/65536/262144 row does not reproduce; every finite soft limit tested from 8192 to 4194304 KB segfaults, only `unlimited` passes; bare `ulimit -s` also sets the hard limit; the gate now raises soft to unlimited. Keep the original rows and the sentence about a bounded value, marked as superseded rather than deleted.
- `plugins/soleur/test/preflight-discoverability-test.test.ts` — `BASELINE_DECLARED_PROBES` 111 -> 112 with the PLACEMENT/TRUTH/NO SUBSTITUTE comment its failure text asks for (this plan's `discoverability_test` declares `credentials_required`; measured on this branch with the plan on disk: "Expected: 111, Received: 112"). PLACEMENT: a correctly-indented child of the `discoverability_test:` sub-block, value on one line. TRUTH: the probe reads the live-verify job's log through the authenticated Actions job-log endpoint with `GH_TOKEN`. NO SUBSTITUTE: the `RESULT:` line exists only inside that log. Do this FIRST in the work phase: committing this plan already moved the ratchet, and the bun lefthook (`*.{ts,tsx,js,jsx}` glob) does not run on a markdown-only commit, so the red surfaces only in CI. Re-measure at the base the PR finally merges with (a sibling may take 112 first).
- `scripts/test-all.sh` — one explicit `run_suite "scripts/live-verify-runner-pin-13706" bash scripts/followthroughs/live-verify-runner-pin-13706.test.sh` line, with a one-line comment, next to the other follow-through registrations.

## Files to Create

- `plugins/soleur/test/playwright-host-runner-pin.test.sh` — the Guard 1 suite (auto-registered by `SUITE_GLOBS`).
- `scripts/followthroughs/live-verify-runner-pin-13706.sh` — the Guard 2 probe (executable).
- `scripts/followthroughs/live-verify-runner-pin-13706.test.sh` — hermetic exit-code harness for the probe with a stubbed `gh`.

## Open Code-Review Overlap

Checked 2026-12-08: `gh issue list --label code-review --state open --json number,title,body --limit 200` (101 issues) then `jq --arg path` per planned path.

- #7942 ("Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate") names `scripts/test-all.sh`. **Acknowledge:** this plan adds one `run_suite` line and names its new suites `*.test.sh`, so it neither fixes nor worsens the `*.mutation.sh` registration gap; Guard 1's mutation rows live inside the `.test.sh` suite, which is exactly the shape #7942 asks for.

No other planned path appears in an open code-review issue.

## Implementation Phases

### Phase 1 — Guard first (RED)

1. Write `plugins/soleur/test/playwright-host-runner-pin.test.sh` per Guard 1 (below), including its mutation and harness rows. Run it against the current tree: it must FAIL on live-verify's `ubuntu-latest` (this is the failing test for the fix, `cq-write-failing-tests-before`).
2. Write `scripts/followthroughs/live-verify-runner-pin-13706.test.sh` per Guard 2's matrix against a not-yet-existing probe: RED.
3. In `review-scan-gate.test.sh`, add the stack-limit arms T7, T8, T8b, T10, T11: T7, T8, T8b and T11 are RED against the current script (on this host the stub records 16384 in T7, not the hard limit); T10 is a regression guard and is green before and after.

### Phase 2 — Pin and prose (GREEN for Guard 1)

1. Pin `live-verify` to `ubuntu-24.04` with the undo-trigger comment; refresh the two workflow comments.
2. File the tracking issue "ci: bump @playwright/test (and the e2e container tag+digest in lockstep) and move live-verify to ubuntu-26.04" (labels `type/chore`, `domain/engineering`; milestone from `knowledge-base/product/roadmap.md`, else "Post-MVP / Later"), body citing #13706, the CTO undo trigger and the cached-platform evidence (1.62+ lists ubuntu26.04; review correction: 1.61.0+). Put its number in the pin comment and the ADR amendment.
3. File ONE cleanup issue (CTO Q8): delete `scripts/watch-live-verify-pass.sh` and `.github/workflows/live-verify-pass-watch.yml` (no-op since issue 5463 closed, as the script's own header anticipates), citing the echoed-source false-match defect measured in this plan. Not deleted in this PR.
4. Edit the `run.ts` and `cookie-injection.test.ts` comments; add the ADR-064 amendment and clause fix.
5. Guard 1 suite: GREEN.

### Phase 3 — Follow-through probe (GREEN for Guard 2)

1. Write `scripts/followthroughs/live-verify-runner-pin-13706.sh` (CTO Q8, Q9), modelled on `scripts/followthroughs/deploy-channel-first-run-log-13587.sh`: `REPO='jikig-ai/soleur'` hard-coded (the sweeper runs probes under `env -i`); `gh run list --repo "$REPO" --workflow web-platform-release.yml --event workflow_run --limit 100 --json databaseId,status,createdAt`, newest first; for each completed run, `gh api "repos/$REPO/actions/runs/<id>/jobs?per_page=100"` (validate shape, `total_count` <= array length else `TRANSIENT:`), keep the job named exactly `live-verify` whose `labels` equal `["ubuntu-24.04"]`; skip it when its step "Run live-verify harness (verdict enforced by the Enforce step)" concluded `skipped` (non-triggering release); otherwise fetch that step's log (`gh api --allow-escape-sequences "repos/$REPO/actions/jobs/<job-id>/steps/<n>/logs"`, `<n>` = that step's `number` from the jobs payload) and, on a line matching `^[0-9TZ:.-]+ RESULT: PASS`, print the matched line and `exit 0`. After the walk: `NO-PASS: pinned=<n> runs=<m>` on stdout and `exit 2`. Any gh/jq failure: a `TRANSIENT:` stderr line, then continue the walk (a later PASS still wins, G12) and end at `exit 2`. No `exit 1` path. No `: "${VAR:?}"`. The header comment states the sweeper's action per exit code and why there is no exit 1 (#8296 sliding-window rule).
2. Register its test in `scripts/test-all.sh`; Guard 2 suite GREEN; `bash scripts/lint-followthrough-varq-ban.sh` clean.

### Phase 4 — #10082 (separate commit)

1. Wrap both semgrep attempts as described in Files to Edit; T7, T8, T8b, T10, T11 GREEN; the whole `review-scan-gate.test.sh` GREEN (existing byte-equality receipt rows unchanged).
2. Real-semgrep check exactly as AC-9 states it (soft limit set inside the command, a `.ts` file included on purpose); expect `SOLEUR_REVIEW_SCAN_GATE ok` with `rules=` > 0 and empty stderr; record the receipt line in the PR body. Run vitest-backed checks for `cookie-injection.test.ts` without any `ulimit -v` cap (learning 2026-10-08-a-pair-run-needs-a-real-base-checkout-and-the-mandated-ulimit-aborts-vitest-on-both-sides.md).
3. Add the dated correction to the 2026-12-08 learning.

### Phase 5 — Ship-time enrollment (inside `soleur:ship`, before marking ready)

1. Copy the probe to the main checkout's `scripts/followthroughs/` (untracked) so the directive gate resolves it, then edit #13706's body to add, at column 0 outside any fence: `<!-- soleur:followthrough script=scripts/followthroughs/live-verify-runner-pin-13706.sh earliest=<filing time + 72h, YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->`, and add the `follow-through` label. `earliest=` must fall after the merge: `scripts/sweep-followthroughs.sh` skips on `earliest` (the `not yet reached -- skipping` branch) BEFORE its `missing in repo HEAD` existence check, so a probe not yet on `main` is skipped, not refused. If the PR has not merged 24h before `earliest`, push `earliest` forward. The probe's runner-label selection, not `earliest`, excludes pre-pin runs.
2. PR body: `Ref #13706`, `Ref #10082`, `Ref #11637`; a `## Changelog` section; `semver:patch`.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly; the change is CI-only. Indirectly, if the pin did not take effect, every release touching the chat / WebSocket / session-auth paths would keep going red without verifying the deployed app, so a regression that drops a user's new conversation from the Recent Conversations rail (the #5391/#5436 class) would reach users with no post-deploy check catching it.
**If this leaks, the user's data / workflow / money is exposed via:** no new vector. The job keeps the same `DOPPLER_TOKEN_PRD` secret, the same redaction pipeline and the same GitHub-hosted runner class (24.04 instead of 26.04). The semgrep change runs only on the operator's own machine against files already in the PR.
**Brand-survival threshold:** none

- threshold: none, reason: the diff touches a sensitive-path workflow (`web-platform-release.yml`) only to change the runner label of a post-deploy check and its comments; no secret, permission, step, data path or user-facing surface changes.

## Observability

```yaml
liveness_signal:
  what: one gate=live-verify Sentry event per deploy-arm release run (result PASS / FAIL / CANT-RUN / SKIPPED), plus the job step summary line "live-verify: result=<R> level=<L> block=<B>"; for the probe, the daily follow-through sweeper run
  cadence: every deploy-arm release (several per day); sweeper daily
  alert_target: Sentry (gate=live-verify, existing alerting) and a red release run; the sweeper closes #13706 on probe exit 0 and leaves it open on exit 2 (the probe has no exit 1, CTO Q9)
  configured_in: .github/workflows/web-platform-release.yml (emit step, unchanged); .github/workflows/scheduled-followthrough-sweeper.yml (existing)
error_reporting:
  destination: Sentry event (emit step), ::error/::warning annotations on the release run, sweeper issue comment; review-scan-gate.sh writes its stack diagnostic to stderr of the local review session
  fail_loud: true
failure_modes:
  - mode: chromium install fails again on the pinned runner (image change, Playwright CDN outage)
    detection: install step conclusion=failure, emit records CANT-RUN:no-result-line:outcome=skipped BLOCK=1, release run red; the probe keeps exiting 2 (`NO-PASS: pinned=<n>`) so #13706 stays open
    alert_route: red release run + Sentry gate=live-verify level=error
  - mode: someone moves the job to a floating label or an unsupported OS (or adds a host Playwright install on one, or bumps Playwright without revisiting the allowlist)
    detection: plugins/soleur/test/playwright-host-runner-pin.test.sh fails in the required test-scripts shard
    alert_route: PR check red before merge
  - mode: harness runs but FAILs or CANT-RUNs for an unrelated reason on this PR's own release
    detection: RESULT line in the job log + Sentry event; probe keeps exiting 2 (no PASS yet)
    alert_route: existing live-verify alerting; #13706 stays open until a PASS
  - mode: semgrep still crashes because the host's hard stack limit is finite
    detection: stderr line "review-scan-gate: semgrep stack soft=<v> hard=<v>" (printed only when the raise left a finite soft limit) or "review-scan-gate: semgrep rc=<n> stack soft=unlimited" (non-0/1 exit despite the raise), then the unchanged "refuse semgrep-status" receipt and its next: line
    alert_route: the review session (local tool; no server surface)
logs:
  where: GitHub Actions run logs for web-platform-release.yml (job live-verify) and scheduled-followthrough-sweeper.yml; Sentry events
  retention: GitHub Actions default log retention; Sentry project retention
discoverability_test:
  command: bash scripts/followthroughs/live-verify-runner-pin-13706.sh
  expected_output: "RESULT: PASS or NO-PASS:"
  credentials_required: "GH_TOKEN (actions:read) — the PASS signal is the RESULT line inside the live-verify job log, and the job-log endpoint requires authentication even on this public repository; no unauthenticated endpoint exposes it"
```

## Guard Contract

### Guard 1 — playwright-host-runner-pin

**Property.** No workflow job that installs Playwright browsers on the runner host (a job with no `container:`) runs on a runner whose OS the lockfile's Playwright cannot install chromium on: its `runs-on` must be a member of the closed allowlist `{ubuntu-22.04, ubuntu-24.04}`, and that allowlist is valid only for the `@playwright/test` version it was written for (1.58.2) (CTO Q2 as amended by Q7).

**Assembly.** The chokepoint is the set of workflow definitions GitHub executes: every tracked `*.yml`/`*.yaml` directly under the repo-root `.github/workflows/`, enumerated with `git ls-files` under the suite's `ROOT` argument (default: the repo root), parsed with PyYAML. GitHub runs no other directory; the one nested file (`apps/web-platform/.github/workflows/constraint-gates.yml`, a scaffold) is out of scope (CTO Q10a). Reusable workflows are themselves files in that set, so a `uses: ./.github/workflows/x.yml` job is covered through the called file's own jobs. For each job, `run:` text is normalized by dropping shell comment lines (`^[[:space:]]*#`) and then joining backslash-continued lines, then a job is host-installing when it has no `container:` key and any step's `run` matches `playwright(@[^[:space:]]+)?[[:space:]]+install` (covers `npx playwright install`, `bunx playwright install`, `npx -y playwright@1.58.2 install`, `playwright install-deps`). Accepted `runs-on`: a string in the allowlist, or a one-element list holding one; anything else fails (`ubuntu-latest`, `ubuntu-26.04`, a `${{ }}` expression, a mapping, a multi-label list). Second input: `apps/web-platform/package-lock.json` (plain JSON) — the suite fails if `packages["node_modules/@playwright/test"].version` is not `1.58.2`, and fails if the image tag of the `ci.yml` `e2e` job's `container.image` (`mcr.microsoft.com/playwright:v<X>-...`) is not `v<lockfile version>` (that job only: `ci.yml` `critical-css-gate` (line ~2873) and `deploy-docs.yml` (line ~90) deliberately run v1.60.0-jammy images, CTO Q10d). Both failure messages print the bump checklist: lockfile, the `e2e` container tag AND digest, the live-verify pin and its comment, the allowlist, the probe's pinned label, the ADR-064 amendment. Third input: every tracked `package.json` — the suite fails if any `scripts` entry matches the install regex (none today), with a message telling the author to extend the guard, because `npm run`/`bun run` indirection is not resolved. Boundary (asserted by a census row): composite actions under `.github/actions/**` and `scripts/**` called from `run:` steps — the suite fails if `git grep -nE 'playwright(@[^ ]+)?[[:space:]]+install'` finds a hit there on a line that is not a comment (`^[[:space:]]*#` lines are filtered; today the only hit is the comment in `scripts/watch-live-verify-pass.sh`). The production `apps/web-platform/Dockerfile` is out of scope (an image, not a runner).

**Mutation matrix.**

| # | Mutation (applied to a temp copy of the tree) | Expected |
|---|---|---|
| M1 | live-verify `runs-on: ubuntu-24.04` -> `ubuntu-latest` | RED |
| M2 | live-verify `runs-on` -> `ubuntu-26.04` (a literal pin outside the allowlist) | RED |
| M3 | live-verify `runs-on` -> `${{ matrix.os }}` | RED |
| M4 | Add a second workflow file whose host job runs `bunx playwright install chromium` on `ubuntu-latest`, after the compliant live-verify | RED (second member) |
| M5 | Change the install line to `npx -y playwright@1.58.2 install --with-deps chromium` and the label to `ubuntu-latest` | RED (spelling) |
| M6 | Split the install across a continued line (`npx playwright \` newline `install chromium`) on an `ubuntu-latest` host job | RED (continuation join) |
| M8 | Add `run: npx playwright install chromium` to a composite action under `.github/actions/` | RED (census row) |
| M9 | Add `"pw:install": "playwright install chromium"` to the `scripts` of `apps/web-platform/package.json` | RED (indirection census) |
| M10 | Change the lockfile's resolved `@playwright/test` version to `1.60.0` | RED (allowlist tripwire) |
| M11 | Delete live-verify's install step so the scan finds zero host-installing jobs | RED (dispatch floor: ">= 1 host-installing job found") |
| M12 | Change the `e2e` job's container tag to `v1.60.0-jammy` with the lockfile at 1.58.2 | RED (container lockstep) |
| M13 | live-verify `runs-on: [ubuntu-24.04, self-hosted]` (multi-label list) | RED |
| M14 | live-verify `runs-on: [ubuntu-latest]` (one-element list, floating) | RED |
| M15 | live-verify `runs-on: {group: x}` (mapping) | RED |

**Harness rows.**

| # | Edit | Expected |
|---|---|---|
| H1 | Comment out the per-job check loop | RED via the `MIN_ASSERTIONS` floor (never `-eq`) |
| H2 | Must-PASS non-canonical: a job with `container: mcr.microsoft.com/playwright:...` on `ubuntu-latest` running `npx playwright install` | PASS |
| H3 | Must-PASS non-canonical: `runs-on: [ubuntu-22.04]` (one-element list, other allowlist member) on a host-installing job | PASS |
| H4 | Must-PASS: a shell comment line `# npx playwright install chromium` inside a `run: |` block of a host job on `ubuntu-latest` (YAML comments never reach the scan; this is the case that does, and the comment filter must drop it) | PASS |
| H5 | Must-PASS: `npm install --no-save playwright@1.60.0` in a host job (installs the npm package, not browsers; the regex requires `playwright` before `install`) | PASS |
| H6 | Must-PASS: a `# npx playwright install chromium` comment line in a file under `scripts/` (the census comment filter) | PASS |

Fixture harness (CTO Q10c): for each row, build a fresh fixture with `git archive <ref> .github/workflows .github/actions scripts apps/web-platform/package.json apps/web-platform/package-lock.json <other tracked package.json files> | tar -x -C "$fx"`, then `git init -q && git add -A` inside it using the clean git environment (`plugins/soleur/AGENTS.md` §Test Fixture Conventions; never inherit `GIT_DIR`/`GIT_INDEX_FILE`), apply the mutation, `git add -A` again, and assert BOTH that it landed (the staged tree differs from the pre-mutation one) and that the mutated path is in the suite's scanned-file list (printed by the suite in a debug mode) before reading the verdict. AC-3's "red on main" is the same harness with `<ref>` = `origin/main` and no mutation.

**Anchor.** The allowlist and the 1.58.2 tripwire are stored literals in the suite. A weakening (adding `ubuntu-26.04`, or moving the tripwire version) must edit the suite, and the tripwire also moves only together with `apps/web-platform/package-lock.json`, so a Playwright bump and an allowlist change land in the same reviewed diff; the ci.yml `e2e` container comment already requires that bump to move the container digest too.

### Guard 2 — live-verify-runner-pin-13706 follow-through probe

**Property.** The probe exits 0 only when some `workflow_run` release of `web-platform-release.yml` has a job named exactly `live-verify` with `labels == ["ubuntu-24.04"]` whose harness step log carries a real `RESULT: PASS` line (message text starting right after the timestamp); in every other case it exits 2, printing `NO-PASS: pinned=<n> runs=<m>` or a `TRANSIENT:` line. It never exits 1 (CTO Q8, Q9).

**Assembly.** One chokepoint per input: `gh run list --workflow web-platform-release.yml --event workflow_run` (run set, newest first), `gh api repos/$REPO/actions/runs/<id>/jobs?per_page=100` (job name, `labels`, harness step number and conclusion), `gh api repos/$REPO/actions/jobs/<job-id>/steps/<n>/logs` (harness step log, `^[0-9TZ:.-]+ RESULT:` anchor followed by a space). No timestamp floor.

**Mutation matrix.**

| # | Stubbed `gh` scenario | Expected |
|---|---|---|
| G1 | One pinned live-verify job, harness step `success`, log line `2026-12-09T10:00:00.0000000Z RESULT: PASS` | 0, stdout carries the matched line |
| G2 | One live-verify job labelled `["ubuntu-latest"]` with a real `RESULT: PASS`, nothing pinned | 2, `NO-PASS: pinned=0 runs=1` (label selection) |
| G3 | Newest pinned job harness step `skipped` (non-triggering), an older pinned job with `RESULT: PASS` | 0 (second member); the stub's call log shows no step-log fetch for the skipped job |
| G4 | Newest pinned job with install `failure` and `RESULT: CANT-RUN:no-result-line:outcome=skipped`, an older pinned job with `RESULT: PASS` | 0 (any PASS in the window wins) |
| G5 | Only a pinned job with install `failure` | 2, `NO-PASS: pinned=1 runs=1`, no `TRANSIENT:` (no exit-1 path) |
| G6 | Pinned job, log `RESULT: FAIL` | 2 |
| G7 | `gh run list` exits non-zero | 2, stderr starts `TRANSIENT:` |
| G8 | Pinned job whose log holds only the echoed step source (the emit-step case arm `"RESULT: PASS"*) RESULT="PASS"; LEVEL="info" ;;` indented after the timestamp, ANSI-prefixed) and a real `RESULT: CANT-RUN:browser-launch:Error` line | 2 (echoed source never counts) |
| G9 | A job named `live-verify-extra` (not exactly `live-verify`) pinned with `RESULT: PASS` | 2 (job-name selection) |
| G10 | Step-log fetch fails for the only pinned job | 2, `TRANSIENT:` |
| G11 | Jobs payload with `total_count` 120 and 100 jobs | 2, `TRANSIENT:` (truncation is never read as absence) |
| G12 | Newest pinned job's log fetch fails, an older pinned job has `RESULT: PASS` | 0 (a PASS wins over another job's fetch failure) |
| G13 | Jobs reply is `{"message":"Not Found"}` for one run and the run list is not JSON in a second case | 2, `TRANSIENT:` (unreadable replies never exit 1 or 0) |
| G14 | An `in_progress` run whose pinned job already logs `RESULT: PASS` | 2 (only completed runs count) |

**Stub contract.** The `gh` stub accepts exactly the argument vectors the probe is specified to send (`run list` with `--repo`, `--workflow web-platform-release.yml`, `--event workflow_run`, `--limit 100`, `--json`; `api` jobs path with `per_page=100`; `api --allow-escape-sequences` step-log path) and answers anything else with exit 64 plus a line in `$arm/gh.refused`; every row asserts `gh.refused` is empty, so dropping a flag reddens the suite (the sibling `deploy-channel-first-run-log-13587.test.sh` stub keys on `$1 $2` only and would not).

**Harness rows.** H7: a must-PASS non-canonical log where the real PASS line is followed by trailing text (`RESULT: PASS (rail row rendered in 2.1s)`) -> 0. H8: replace the stub's jobs handler with one that drops `labels` -> the suite must go RED on G2 (proves G2 tests the label filter, not a stub that never returns the unpinned job). H9: dispatch floor (`MIN_ASSERTIONS`, never `-eq`).

**Anchor.** No stored value; the pinned label in the probe is the same literal the workflow carries, and a change to either is visible in review (and listed in Guard 1's bump checklist). The probe never decides from a step's conclusion for PASS (the harness step is `continue-on-error: true`), only from the log line.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "fix #13706 (live-verify CANT-RUN: Playwright cannot install chromium on the ubuntu-26.04 runner, which blocks every triggering deploy)" [brief] | Phase 2 pin; Files to Edit `web-platform-release.yml` | mapped |
| 2 | "Pin the `live-verify` job to `ubuntu-24.04` until the pinned Playwright supports 26.04, or" [issue #13706] | Phase 2 pin (chosen option, CTO Q1) | mapped |
| 3 | "run it in the `mcr.microsoft.com/playwright:<version>-noble` container the e2e job already uses, or" [issue #13706] | — | descoped — justification: CTO Q1 rejected (gh/jq/Doppler would need installing in the container) |
| 4 | "bump `@playwright/test` to a release that supports ubuntu26.04." [issue #13706] | Phase 2 step 2 tracking issue | descoped — justification: CTO Q1 moved it to its own PR with e2e evidence; tracked by the new issue |
| 5 | "Re-evaluate when: the live-verify job installs chromium on its runner, and a triggering deploy records `RESULT: PASS`." [issue #13706] | Phase 3 probe; Phase 5 enrollment; `run.ts` comment edit | mapped |
| 6 | "consider #10082 (raise the soft stack limit in review-scan-gate.sh; 32768 KB was measured to be enough), and include it only if it fits cleanly" [brief] | Phase 4 (unlimited soft limit; 32768 premise corrected) | mapped |
| 7 | "Check other workflows in the repo for how they handle ubuntu-26.04 / Playwright (e.g. the e2e job's container) so the fix is consistent" [brief] | Research Insights census; pin matches ci.yml precedent | mapped |
| 8 | "also check whether any other job that installs Playwright browsers on ubuntu-latest has the same latent defect, and scope it in or file it" [brief] | Census (none found) + Guard 1 | mapped |
| 9 | "Choosing among the #13706 fix options is a technical fork: spawn `soleur:engineering:cto` ... and record the ruling" [brief] | decision-challenges.md Q1-Q11 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `web-platform-release.yml` pin + comments | asks 1-2 | asked |
| Tracking issue for the Playwright bump | ask 4 | asked |
| `run.ts` comment edits | ask 5 ("a triggering deploy records `RESULT: PASS`") | asked |
| `cookie-injection.test.ts` comment | — | inferred — justification: the same falsified "ubuntu-latest" claim as `run.ts`; leaving one copy stale contradicts the fix it sits beside |
| ADR-064 amendment | — | inferred — justification: ADR-064 states the bundled chromium is used "on ubuntu-latest CI, where the bundled chromium installs cleanly", which this change makes false (CTO Q5) |
| `playwright-host-runner-pin.test.sh` (Guard 1) | ask 8 | asked |
| Follow-through probe + its test + `test-all.sh` line | ask 5 | asked |
| `preflight-discoverability-test.test.ts` ratchet bump | — | inferred — justification: this plan's `discoverability_test` declares `credentials_required`, which moves the repo-global `BASELINE_DECLARED_PROBES` count; without the bump CI's bun battery is red |
| Cleanup issue for the retired live-verify watcher | — | inferred — justification: CTO Q8; the watcher shares the echoed-source false-match this plan measured, and its own header asks for deletion |
| `review-scan-gate.sh` + its test | ask 6 | asked |
| Learning correction | ask 6 ("32768 KB was measured to be enough") | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `apps/web-platform`, `knowledge-base`, `plugins/soleur`, `scripts`
- Planned files: 12 | Estimated changed lines: ~600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over the root threshold only because the carriers of one fix live in different roots (the ADR and learning in `knowledge-base/`, the probe in `scripts/`). The one separable seam is #10082 (`review-scan-gate.sh`, its test, the learning note); it stays in per CTO Q4 because this PR's own `soleur:review` runs that gate on this host, and it lands as its own commit so a revert is one commit.

## Acceptance Criteria

### Pre-merge

- [ ] AC-1: `.github/workflows/web-platform-release.yml` job `live-verify` has `runs-on: ubuntu-24.04`, and the only lines changed in that file are the `runs-on` line and comment lines inside the `live-verify:` job (`git diff origin/main...HEAD -- .github/workflows/web-platform-release.yml` shows no change to any `if:`, `env:`, `run:` or `uses:` line).
- [ ] AC-2: The pin's comment names the undo trigger (lockfile Playwright supports `ubuntu26.04-x64` in lockstep with the `e2e` container AND ubuntu-24.04 retirement announced) and the tracking issue's number; that issue exists and is OPEN.
- [ ] AC-3: `bash plugins/soleur/test/playwright-host-runner-pin.test.sh` passes on the branch and fails when pointed at `origin/main`'s workflow tree (M1 is main's live state), and every row of Guard 1's mutation (M1-M6, M8-M15) and harness (H1-H6) tables is a case in the suite; `bash scripts/lint-orphan-test-suites.sh` reports no orphan, and if the affected-tests census reports the suite UNCLASSIFIED (sharp edge #7243: a workflow-YAML suite under `plugins/soleur/test/` needs an `AFFECTED_*_PATHS` declaration), the declaration it names is added and the substitute gate (CI's full battery) is stated in the PR body.
- [ ] AC-4: `git grep -n 'ubuntu-latest' -- apps/web-platform/scripts/live-verify apps/web-platform/test/live-verify` returns nothing, and the live-verify job's comments in the workflow no longer describe the runner as `ubuntu-latest`.
- [ ] AC-5: ADR-064 carries `## Amendment 2026-12-08 — live-verify runner pinned to ubuntu-24.04 (#13706)`, the "Runner browser + cookie shape (#5485)" clause names the pinned runner, and the 2026-06-17 quote is byte-identical to `origin/main`.
- [ ] AC-6: `bash scripts/followthroughs/live-verify-runner-pin-13706.test.sh` passes with every Guard 2 row (G1-G14, H7-H9) as a case and an empty stub refusal log; `grep -nE '\bexit 1\b' scripts/followthroughs/live-verify-runner-pin-13706.sh` returns nothing; `bash scripts/lint-followthrough-varq-ban.sh` exits 0; `bash scripts/lint-orphan-test-suites.sh` reports no orphan.
- [ ] AC-7: `bash plugins/soleur/skills/review/test/review-scan-gate.test.sh` passes, including T7, T8, T8b, T10, T11, and its pre-existing receipt-equality rows are unchanged (`git diff` of that file adds lines only inside the stub and the new arms).
- [ ] AC-8: In `review-scan-gate.sh`, the only new `ulimit` calls use `-S` or `-H` (no bare `ulimit -s`; checked by `grep -nE 'ulimit[[:space:]]+-s' plugins/soleur/skills/review/scripts/review-scan-gate.sh` returning nothing) and they sit inside the subshell that runs semgrep.
- [ ] AC-9 (amended 2026-12-08, CTO Q12): real-semgrep proof of the #10082 stack fix on this host; precondition printed first: `ulimit -H -s` is `unlimited`; the `.ts` target is deliberate (a segfault on any `.ts` file is the #10082 symptom). Three runs, outputs pasted in the PR body. (a) Gate run `( ulimit -S -s 16384; bash plugins/soleur/skills/review/scripts/review-scan-gate.sh apps/web-platform/scripts/live-verify/run.ts plugins/soleur/skills/review/scripts/review-scan-gate.sh )`: stderr carries `review-scan-gate: semgrep rc=2 stack soft=unlimited` and no `stack soft=<number>` line; the `refuse` receipt is attributed to #13241. (b) Direct run of the gate's five configs on run.ts under `ulimit -S -s unlimited` with `--json` (no `--metrics=off`: semgrep refuses `--config=auto` with metrics off): `Ran N rules on 1 file` (N > 0), `Scan completed successfully`, every JSON `errors[]` entry a `Rule parse error` naming only `soleur.tls-cert-verification-defeated`, none containing `exited with -11` or `Segmentation`. (c) Negative control: (b) under `ulimit -S -s 16384`; semgrep's stderr carries `semgrep-core exited with -11` (measured: it lands on stderr, while JSON `errors[]` reports `the engine was killed`). If (c) does not segfault, AC-9 is unproven, not passed. The original form (gate `ok`, `rules=` > 0, empty stderr) applies again once #13241 lands, recorded on #13241.
- [ ] AC-10: The 2026-12-08 learning keeps its original §3 rows and gains a dated correction paragraph stating that finite limits 8192-4194304 KB segfault and only `unlimited` passes.
- [ ] AC-11 (amended 2026-12-08, CTO Q12): this PR's own `soleur:review` runs the scan gate. An `ok` receipt shows nonzero `scanned=` or `rules=`. A `refuse semgrep-status` receipt must (1) show the gate's `review-scan-gate: semgrep rc=2 stack soft=unlimited` stderr line, not a finite `stack soft=`; (2) rerun the gate's configs by hand on the same changed files under `ulimit -S -s unlimited`, quoting `Ran N rules on M files` (N > 0) and the `errors[]` entries, which name only `soleur.tls-cert-verification-defeated` and contain no `exited with -11`; (3) record the refusal as a deviation caused by #13241. Any other cause of `refuse semgrep-status` fails AC-11.
- [ ] AC-12a: `plugins/soleur/test/preflight-discoverability-test.test.ts` `BASELINE_DECLARED_PROBES` equals the count `bun test plugins/soleur/test/preflight-discoverability-test.test.ts -t 'G1 the number of plans'` receives at the merge base the PR is tested on (112 at `f3d4cb71ee`), with the PLACEMENT/TRUTH/NO SUBSTITUTE comment.
- [ ] AC-12b: The cleanup issue for `scripts/watch-live-verify-pass.sh` + `.github/workflows/live-verify-pass-watch.yml` exists and is OPEN, and neither file changes in this PR (`git diff --quiet origin/main...HEAD -- scripts/watch-live-verify-pass.sh .github/workflows/live-verify-pass-watch.yml`).
- [ ] AC-12: The PR body says `Ref #13706`, `Ref #10082`, `Ref #11637` and contains no `Closes`/`Fixes`/`Resolves` keyword for any of them; no file under `docs/legal/` changes; no added line spells the registry proxy image's product name.

### Post-merge

- [ ] AC-13: (enrolled at ship, verified after merge) #13706 carries the `follow-through` label and the column-0 directive for `scripts/followthroughs/live-verify-runner-pin-13706.sh` with `secrets=GH_TOKEN` and an `earliest=` later than the merge time, and the probe is on `main` at that time.
- [ ] AC-14: The deploy-arm release for this PR's merge SHA runs `live-verify` on an `ubuntu-24.04` image (`gh run view --job <id> --log | grep -m1 'Image: '` shows `ubuntu-24.04`), its "Install Playwright chromium (+ OS deps)" step concludes `success`, and its job log carries a `RESULT:` line; `/health` reports the merge SHA (or a descendant) as `build_sha`.
- [ ] AC-15: #13706 closes via the sweeper when a pinned live-verify job records `RESULT: PASS` (the probe's exit 0), not by hand. Before enrollment, run the probe once locally (`GH_TOKEN` from `gh auth token`): it must print `NO-PASS: pinned=0 runs=<m>` with no `TRANSIENT:` line and exit 2 against today's runs (all live-verify jobs are `ubuntu-latest`), proving it cannot close #13706 on pre-pin evidence.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled eleven forks (decision-challenges.md Q1-Q11; Q7-Q11 refine Q2-Q4 after the advisor consult and plan review): pin to `ubuntu-24.04` with an explicit undo trigger and tracking issue; add a cross-workflow host-install guard; fix the falsified comments (which also makes this PR's release a triggering run) and enroll a follow-through; include #10082 with a soft-only unlimited raise scoped to semgrep, no receipt change; amend ADR-064, no new ADR, no C4 change; keep the fail-closed classification.

No Product, Marketing, Legal, Operations, Finance, Sales or Support implications: no user-facing surface, no copy, no vendor, no cost, no data processing change. Product/UX Gate: not applicable (no UI-surface path in the file lists).

## Architecture Decision (ADR/C4)

No new architectural decision (CTO Q5): a runner-label pin applies the repo's existing convention.

### ADR

Amend ADR-064 (dated amendment + one clause, see Files to Edit). No new ADR.

### C4 views

No C4 impact. Checked `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4` for the elements this change touches: the two live-verify edges (`github -> webapp` "Post-deploy live-verify harness ..." and `github -> supabase` "live-verify harness ...") name the job, its trigger gating and its BLOCK semantics but no runner OS, so they stay true; no `.c4` element models a runner image, Playwright version or the local review scan gate (`grep -i 'ubuntu-\|semgrep'` over the three files finds no element description). External actors and systems are unchanged (GitHub Actions, the deployed web app, prod Supabase). `plugins/soleur/test/c4-count-parity.test.sh` is unaffected (no count-bearing edge changes) and runs in the normal suite.

## Test Scenarios

Guard 1 (M1-M6, M8-M15, H1-H6) and Guard 2 (G1-G14, H7-H9) are listed in the Guard Contract. Stack-limit arms in `review-scan-gate.test.sh`:

Host preamble for every stack arm: read `H=$(ulimit -H -s)` once. Arms below assume `H` is `unlimited` (this host, GitHub's ubuntu runners); when `H` is finite the arm expects the finite-limit variant stated in it, and when `H` < 16384 the arm prints a counted `SKIP: <arm> hard stack limit <H> < 16384` instead of failing during setup.

- T7: `( ulimit -S -s 16384; <SUT> )` -> `semgrep.limit` has exactly 1 line equal to `$H`; stderr is empty when `$H` is `unlimited`, else exactly one `review-scan-gate: semgrep stack soft=$H hard=$H` line; receipt unchanged from the corresponding existing arm.
- T8: `( ulimit -S -s 8192; ulimit -H -s 16384 || exit 99; <SUT> )` (soft below hard, so the fallback branch is the one that moves it) -> `semgrep.limit` has exactly 1 line `16384`; stderr carries exactly one `review-scan-gate: semgrep stack soft=16384 hard=16384` line; the gate exits with its normal receipt.
- T8b: T8's limits plus the existing io_uring stub mode -> `semgrep.limit` 2 lines `16384`, `semgrep.args` 2 scan lines, the same receipt as T11, two diagnostic lines on the gate's stderr, and no `review-scan-gate:` text in the `$err` file the retry grep reads.
- T10 (regression guard, green before and after the fix — not part of Phase 1's RED set): run in the `short` stub mode, the one mode that reaches the gate's post-scan python step without the stub itself calling python; `$arm/bin/python3` is a wrapper (not a symlink) that appends `ulimit -S -s` to `$arm/python.limit` then execs the real python3; start `( ulimit -S -s 16384; <SUT> )`; assert `python.limit` has >= 1 line and every line is `16384`, proving the raise is scoped to the semgrep subshell.
- T11: semgrep attempt 2 (the `EIO_BACKEND=posix` retry, driven by the existing io_uring stub mode) -> `semgrep.limit` has exactly 2 lines, both equal to `$H`, so both attempts are covered; with `$H` unlimited, neither the gate's stderr nor `$err` contains `review-scan-gate: semgrep`.
- (T9, "soft already unlimited", is cut: T7 covers that branch, CTO Q11.)
- T12 (existing arm, re-asserted): a stub semgrep exiting with rc 2 still yields `refuse semgrep-status` — the raise does not mask a real failure.

## Dependencies & Risks

- **Risk: GitHub retires the ubuntu-24.04 image before Playwright is bumped.** Mitigated by the tracking issue and the CTO undo trigger; GitHub announces image retirements months ahead.
- **Risk: this PR's own release goes red for an unrelated live-verify reason.** Accepted (CTO Q3); it is a true signal and the follow-through still closes #13706 on a later PASS.
- **Risk: unlimited soft stack lets runaway recursion in semgrep consume memory instead of crashing.** Accepted (CTO Q4): local, one process, bounded by the OOM killer.
- **Dependency:** none on other open PRs; #9051 only references #10082.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `ulimit -s N` without `-S` sets the hard limit too; a test that lowers limits must do so in a subshell, never in the suite's own shell, or later arms inherit a lowered hard limit they cannot raise.
- The follow-through directive must be added to #13706 only after the probe exists in the main checkout (copy it there untracked), or the directive gate reports the script missing.
- Do not spell the registry proxy image's product name in any commit message, PR body or file (several `ubuntu-24.04`-pinned workflow filenames contain it; cite them by role, not by name).
- Stage new suites and the probe (`git add`) before running any whole-corpus ratchet or orphan lint: they enumerate with `git ls-files`, so an untracked file is "not scanned", not "clean" (learning 2026-10-26-a-ratchet-that-reads-git-ls-files-ran-green-before-my-files-were-tracked.md).
- The probe's lifetime is the pin's lifetime. Its header names the undo trigger; the Playwright-bump PR that moves live-verify off `ubuntu-24.04` must delete the probe in the same PR, after checking no `follow-through` tracker closed within `CLOSED_LOOKBACK_DAYS` still names it (followthrough-convention.md, "Deleting a probe script leaves live GitHub state behind").
- After enrollment, confirm the sweeper reaches the probe: `DRY_RUN=1 bash scripts/sweep-followthroughs.sh` (from a checkout where the probe exists) logs `directive found (script=scripts/followthroughs/live-verify-runner-pin-13706.sh ...)` for #13706 and, before `earliest`, `not yet reached -- skipping`.
- No existing suite anchors on the live-verify job's `runs-on` or its comment text (`git grep` over `plugins/soleur/test` and `scripts` for `host-isolated`, `ubuntu-latest lacks`, `ubuntu-latest installs`; `workflow-run-deploy-invariants.test.sh` reads live-verify's `if:` only), so the comment refresh moves no other suite's anchor.
