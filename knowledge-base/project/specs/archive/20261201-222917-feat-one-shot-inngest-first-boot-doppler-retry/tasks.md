---
lane: single-domain
plan: knowledge-base/project/plans/2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md
---

# Tasks - feat-one-shot-inngest-first-boot-doppler-retry

PR body: `Ref #12742`, no closing keyword.

## 1. RED

- [x] 1.1 Append the R1 to R6 block to `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` (plan Phase 1 conditions), before `UNCONDITIONAL_ASSERTIONS=`.
- [x] 1.2 Correct the header sentence "Static grep + AWK only"; raise `BOOTSTRAP_MIN_ASSERTIONS` 215 to 221.
- [x] 1.3 Run: R1 and R3 fail (R3: exit 22, 1 request). Record, commit.

## 2. GREEN

- [x] 2.1 `cloud-init-inngest.yml`: `-m 60 --retry 5 --retry-all-errors`; drop `chmod +x /usr/local/bin/doppler` and `rm /tmp/doppler.tar.gz`; one comment line.
- [x] 2.2 Run the suite: green, `BOOTSTRAP_SUITE_OK`.
- [x] 2.3 Scope row S1 (joined checksum): only if the operator says yes; else file the follow-up.

## 3. Verify

- [x] 3.1 `inngest-userdata-budget.sh` without `--cap-only`: >= 384 B (expected 388 B).
- [x] 3.2 `bun test test/cloud-init-user-data-size.test.ts` from `plugins/soleur`: 87 pass.
- [x] 3.3 Both pinned archives: sha256 and `-rwxr-xr-x`.
- [ ] 3.4 Plan Phase 3 items 4 to 8 (suites, `run-all.sh`, `scan-ancestor-signal-helpers`, fixture lints).
- [x] 3.5 Time the zot-pull mutation suite before and after; under 600 s.
- [x] 3.6 Mutation rows 1 to 9, each applied once and seen RED.

## 4. Merge gate

- [x] 4.1 PR 13256 merged, branch synced, 3.1, 3.2 and the suites re-run (bootstrap suite locally, the rest via CI).
- [ ] 4.2 No infra apply, host-group run or cutover run in flight; PR 13153 unmerged; no `[skip-web-platform-apply]`.
- [ ] 4.3 After merge: read the release and apply runs to the end. No other production step.
