# Tasks (#14995)

Plan: [2026-12-30-chore-route-injector-watch-alert-plan.md](../../../plans/2026-12-30-chore-route-injector-watch-alert-plan.md).
Rulings: [decision-challenges.md](./decision-challenges.md). Tests first in each phase. Run only the suite of the file you changed, one at a time;
CI runs the rest.

## 1. The word and the second heartbeat

- [x] 1.1 Watch suite: `unset GITHUB_OUTPUT` at the top; expected words for the listed cases; the new case (failed canary beside a critical finding);
      one more summary field; workflow contract for three jobs; Guard 1 rows; raise `MIN_TESTS`. See it fail.
- [x] 1.2 `scripts/egress-injector-watch.sh`: `CVE_PROBLEMS=""`, the `FINDINGS` word, the summary field, the output line before the final `exit 1`.
- [x] 1.3 `scheduled-egress-injector-watch.yml`: step id, job output, job `findings-heartbeat`, header.
- [x] 1.4 Watch suite green.

## 2. Terraform and the ledgers

- [x] 2.1 `sentry-monitor-iac-parity.test.ts` (select by slug, drop the unrouted test, add the block-equality test) and
      `function-registry-count.test.ts`. See them fail.
- [x] 2.2 `cron-monitors.tf` and `cron-monitor-alerts.tf`.
- [x] 2.3 `alert-reference.json` from the local read-only plan, or from the CI artifact.
- [x] 2.4 Counts: README, audit script, expense row, `model.c4`; regenerate `model.likec4.json`.
- [x] 2.5 Green: both TypeScript tests, the routing-parity test, `sentry-monitors-audit.test.sh`, `c4-count-parity.test.sh`.

## 3. The probe

- [x] 3.1 Probe suite: `curl` stub, the exit rows, both-routed with each status and without a token, the tracked file. See it fail.
- [x] 3.2 `scripts/followthroughs/injector-watch-routing-14436.sh`, header included.
- [ ] 3.3 Green: the probe suite and `tests/scripts/test-argv-bearer-sweep.sh`.

## 4. Runbook, ADR, pull request

- [x] 4.1 `iron-proxy-rebuild.md`: the items of Phase 4.
- [x] 4.2 ADR-031: the short dated amendment.
- [x] 4.3 Pull request body: merge checks, `Ref` only, the overlap with PR #14988, the expected `::warning::`, and the exact new text for the
      body of #14995. Do not edit the issue.
- [ ] 4.4 Stop at green and reviewed. Do not merge, arm or apply.
