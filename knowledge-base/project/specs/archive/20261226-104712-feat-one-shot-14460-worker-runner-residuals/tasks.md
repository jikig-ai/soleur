---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-25-fix-factory-worker-contract-runner-residuals-plan.md
---

# Tasks: Worker, contract and runner residuals before Apply 0

The plan's item map and Test Scenarios table are the authority for files, rows and mutants. Write the failing row first.
No Terraform, Hetzner or Doppler call. Do not edit `runner-apply.sh` or `runner-scripts.test.sh`. Rows T1 to T22 and
Guards 1 to 4 are named in the plan.

## Phase 1: contract

- [x] 1.1 Load `soleur:typescript-node`
- [x] 1.2 S-01: T22, then the verifier check and TSDoc in `contract/canonical-hmac.ts`
- [x] 1.3 A5: generate `privacy-erase-01` with openssl; update `_provenance.purpose`
- [x] 1.4 Counts to 18 in the Worker suite, the runner suite and `node-runtime.driver.ts`; closed set of two domains in `canonical-hmac-golden.test.ts`

## Phase 2: Worker (DI-4)

- [x] 2.1 `etag` and `putIfUnchanged` in the ports, `adaptCfR2Bucket` (`etagMatches`, or `If-None-Match: *` headers), `CfNativeR2BucketLike` and `FakeR2Bucket` (T9)
- [x] 2.2 Receipt parser and `erasedAtMs` in `readVerifiedTombstone` (T7, T8)
- [x] 2.3 `telemetry.ts`: `runner_purge_receipt_conflict` and `acknowledged_before_erase`
- [x] 2.4 `writeRunnerPurgeReceipt`: read, decide with `beforeCycle`, one conditional put, conflict event and throw when refused; comment naming the step's default retries (T1 to T5)
- [x] 2.5 Workflow: `startedAtIso` from the attempt step as `lastAt`, typed `writeReceipt`, step returns the stored result, the event table of the plan (T1, T4, T6)
- [x] 2.6 Stubs in `worker-runner.integration.test.ts` (P5) and `cf-runtime-runner-credentials.test.ts` (assert `onlyIf`)

## Phase 3: runner

- [x] 3.1 DI-5: temp-then-rename helper for objects, ref, `HEAD` and `config` (T10 to T12)
- [x] 3.2 PERF-1: slot holder with the acquire and release contract of the plan (T13 to T17)
- [x] 3.3 PERF-1: `deadline_passed_unsent` and the `sweeper.test.ts` expectation (T18); `ORDER BY deadline_ms` in `store.ts` (T19)
- [x] 3.4 PERF-1r: backoff ceiling from `completedMs`; doc of `failingForMs` (T20)
- [x] 3.5 PERF-1r: per-reason retry count local to `deliver()` (T21)

## Phase 4: guards

- [x] 4.1 Guard 1: `importOffenders(file, text)` and its case table
- [x] 4.2 Guard 2: web-platform erase vector row
- [x] 4.3 Guard 3: both drivers by name in the tsconfig `include`, and the listing row
- [x] 4.4 Guard 4: whole-line helper, three assertions, self-check

## Phase 5: docs

- [x] 5.1 ADR-352 addendum of 2026-12-25 with its three points
- [x] 5.2 Runbook: Diagnosis sentence, query and event list, precondition (viii), tenant admission paragraph
- [x] 5.3 Run the new `jq` on one row built by `buildSentryCompatibleEvent`

## Phase 6: bundles and verification

- [x] 6.1 Rebuild both Worker bundles with Bun 1.4.4, then `--check`
- [x] 6.2 Runner, Worker and web-platform `tsc`; the Node 24 leg (5 s locally)
- [x] 6.3 Mutant battery: one mutant per T row and per guard matrix row; list in the PR body
- [ ] 6.4 Affected gate locally, then CI's required `test` check on the pushed head
  - Local run of 2026-12-26: not green. It selected 193 of 900 suites and stopped at its 2400 s budget, with 90 suites
    unaccounted and 2 killed. Its one failure, `tests/scripts/scratch-residue`, passes when its leaf runs alone. The full
    battery is owed to CI once the PR is ready.
  - Second local run of 2026-12-26: stopped after 52 passing suites, because the owner chose to rely on CI on a busy machine.
- [x] 6.5 PR body: Ref lines only, the mutant list, and the mount-check log note ("same shape, not changed")
- [x] 6.6 #14460: GH-5 reason. #14501: the full duration regeneration must merge before the next PR that edits `runner-scripts.test.sh`
