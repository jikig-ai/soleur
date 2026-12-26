---
feature: feat-one-shot-14571-session-rows-hang
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-26-fix-egress-session-rows-hang-plan.md
issue: 14571
---

# Tasks: session-rows of egress-chain-measure

## 1. Commit A: make the job report

- [ ] 1.1 `session-rows.ts`: print `SESSION_ROW_START row=<id>` as the first statement of the row loop; add it to the file header.
- [ ] 1.2 `measure.test.sh`: run the session harness under `timeout -k 10 480` (no `--foreground`), before `env -i`.
- [ ] 1.3 `measure.test.sh`: add `seconds=<n>`, measured around that command only, to the `row=session-rows` line.
- [ ] 1.4 `egress-chain-measure.yml`: step `timeout-minutes: 12` and the fixed failure text from the plan.
- [ ] 1.5 Local checks: `bash -n`, `lint-workflows.sh`, `tsc --noEmit`, `test-apt-install-retry.sh`.
- [ ] 1.6 Commit and push. Wait until the run completes. Push nothing in between.
- [ ] 1.7 Record the run id and the row that started with no verdict. If the job went silent, stop and re-diagnose.

## 2. Commit B: fix the cause

- [ ] 2.1 RED: drop the cast and annotations on the `mint` stub; keep the failing `tsc` output.
- [ ] 2.2 GREEN: `(_kind, _installationId, opts)` with `permissions: opts.permissions`.
- [ ] 2.3 Add `signalPid` and use it at the three sites; widen the comment in the `finally`.
- [ ] 2.4 `egress-chain-measure.yml`: add `approval/canonical.ts` and `approval/tools.ts` to `paths:`.
- [ ] 2.5 Check that comments hold neither `as never` nor `process.kill(` (AC3, AC4).

## 3. Verify

- [ ] 3.1 Local: `tsc --noEmit`, `eslint` on the harness file, `vitest run test/infra/iron-proxy-image-pin.test.ts`, and the suites `workflow-consumer-suites.sh --base origin/main` selects.
- [ ] 3.2 Push. Read the log with `gh api --allow-escape-sequences`: 27 `verdict=pass`, no other verdict.
- [ ] 3.3 Another failing row: fix harness drift here; file a production regression; never loosen a row.
- [ ] 3.4 PR body: both run ids, the RED output, `Closes #14571`, `Ref #11637`, `Ref #13946`.
- [ ] 3.5 CI's required `test` check is green on the pushed head.
