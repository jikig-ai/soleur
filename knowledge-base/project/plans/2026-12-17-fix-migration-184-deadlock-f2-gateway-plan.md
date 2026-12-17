---
title: "fix: stop migration-184 40P01 from failing the tenant gate, and name an empty F2 gateway capture"
type: fix
date: 2026-12-17
slug: fix-migration-184-deadlock-f2-gateway
branch: feat-one-shot-13831-12978
issue: 13831
closes:
  - 13831
  - 12978
priority: p1
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 4
**Research agents used:** spec-flow analyzer, advisor consult, typescript reviewer, code-simplicity reviewer, CTO devex advisory

### Key Improvements

1. The replay helper takes an injected thunk and reads `.code` off a plain object, so the synthetic tests do not enter `sql.begin`.
2. The F2 arm drains bytes already buffered and detaches `data` before it slices, so a later event cannot change the marker.
3. `never-reached` and `incomplete-headers` are classifier preconditions only for an empty list. A wrong present line stays `candidate:teardown`. `line-mismatch` stays the runtime assertion.

### New Considerations Discovered

- A missing SQLSTATE is not replayed.
- ADR-278 is not edited. Its dated teardown sentences stay history.

## Overview

The required tenant-integration gate runs the legal-acceptance migration 184 suite against the shared dev database. That suite can still abort with Postgres SQLSTATE 40P01, and a later green rerun was recorded without removing the deadlock. In the same pull request, the sandbox-network-access runtime suite can record the expected F2 host asks while the F2 gateway list is empty, which fails the floor check. The remeasure classifier treats that empty list as an inconclusive teardown. This plan makes the migration 184 suite fail the gate only on a non-transient error, and makes an empty F2 gateway list name whether the first F2 request never reached the recording gateway or a completed request was dropped. The production-phase egress-not-running flake stays a sibling and is not closed here. Draft pull request 14351 stays a draft.

## Research Insights

### Premise Validation

Checked on 2026-12-17. Issue 13831 is open, priority p1, body empty, title naming the legal-acceptance migration-184 deadlock (SQLSTATE 40P01) on the required tenant-integration gate. Issue 12978 is open, priority p3, and names `apps/web-platform/test/sandbox-network-access-runtime.test.ts` and `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts`. Both files exist. Issue 12914 is open and is a different flake (production-phase entitled arms, egress-not-running versus gateway-unverified); it stays open. Draft pull request 14351 is open, draft, and its head is `feat-one-shot-13831-12978`. Collision precheck also reported that pull request, which is this branch's draft, and three `test-all.sh` processes owned by a different worktree. This planning pass does not run that suite. No brainstorm document exists. Cloud detect printed `not-local:no-devin-env`. ADR-319 and ADR-278 Decision sections do not forbid a harness retry or an F2 gateway-assertion change.

### Property List

1. The required tenant-integration gate does not fail because the legal-acceptance migration-184 suite raises SQLSTATE 40P01.
2. A later green rerun is not the fix. A non-transient error still fails the test.
3. When F2's asked hosts are 198.51.100.1 and example.test, an empty gateway list is named as either "the first F2 request never delivered a complete line to the recording gateway" or "a complete line was captured and then dropped".
4. That empty list does not pass, and it is not reported as the same inconclusive teardown outcome as a wrong-but-present line list.
5. The change closes only 13831 and 12978, leaves 12914 open, and keeps pull request 14351 a draft.

### Cut List

- Treating a green rerun as the fix buys "the gate is green once" and does not buy property 2. Cut.
- Importing `withTransientRetry` from `apps/web-platform/test/rls-fuzz/harness-fixture.ts` buys a 40P01 replay, and that helper already exists, but it is built for a local disposable Postgres and its comment forbids wrapping an aborted transaction handle. The legal-acceptance suite does not import it. Cut the import. A replay of the whole `scenario()` unit, if the ruling allows one, stays local to that file.
- Editing `apps/web-platform/server/sandbox-network-access.ts` or the production `canUseTool` path buys none of the F2 properties. The empty list is on the allow-all measurement arm. Cut. Issue 12914 remains the production-phase sibling.
- Community flake, quarantine, and Go tooling skills do not implement either property. Skipped, none installed.

### Local findings

The behavioural proof is `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts`. `scenario()` opens one transaction, inserts two `auth.users` rows, runs the body, and rolls back. It rethrows every error except the rollback sentinel, so 40P01 fails vitest. The second client only runs `pg_try_advisory_xact_lock`, which does not wait, so it does not form a cycle with that transaction. Ten checksum cases, and the migration-185 age case in the same file, take `lock table public.legal_acceptance in share row exclusive mode` before `disable trigger`. No other migration-184 case takes that lock. No other `test/server/*.tenant-isolation.test.ts` mentions `legal_acceptance` or `legal_reauth_event`. Many of those files do write `auth.users` in the same vitest invocation. The workflow step runs `npm run test:ci -- test/server/ --project unit --project repo-wide` with `TENANT_INTEGRATION_TEST=1`. The job concurrency key is per ref, so two refs can share the dev database.

`withTransientRetry` retries 40P01 and 55P03 at most three times and warns. It must wrap a complete unit of work, never the inner transaction handle, because an aborted transaction raises 25P02.

Arm F2 in `apps/web-platform/test/helpers/netns-egress-harness.mts` runs `curl` labeled f2-1 against 198.51.100.1 and then `touch .f2-step1`, joined with a semicolon. The recording gateway appends a line only after a buffer contains a full header block, and it writes the 403 after that append. `duringTurn` waits for the marker, tears the forwarder down, and then writes the barrier. The arm's gateway array is the slice of records taken after the query finishes. Asks are the `canUseTool` tap, not the gateway list. `example.test` is asked after teardown, so it is not expected to add a line. An empty array means f2-1 never delivered a complete request. The slice does not drop a line that was already appended.

The `teardown` precondition in `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts` requires both F and F2 gateway line lists to equal `CONNECT 198.51.100.1:443 HTTP/1.1`, plus the step, teardown, and port-closed flags. `apps/web-platform/test/sandbox-network-cache-verdict.test.ts` maps an empty F2 gateway to `candidate:teardown`. No unit test maps that empty list to `baseline:teardown`.

External research is skipped. The mechanisms are local harness code with existing helpers and ADR text. Stack detectors: `stack=nextjs`, `app_dirs=apps/web-platform`, `next` ~16.4.6, `react` ^19.1.0. This change adds no route, no Client Component, and no Server Function. `stack=none` for Mastra. Go is present under `apps/keyward/host` and uncovered by an agent `stack:` field; registry suggestions were skipped because this change does not call Go. Functional-discovery flake tools were skipped for the same install limit and because none of them fix these two harnesses.

### Learnings that bind the plan

- A green isolated run does not explain a failure under the concurrent suite (`knowledge-base/project/learnings/2026-05-30-shared-live-db-integration-test-cross-service-clock-skew-flake.md`).
- Do not weaken an assertion to tolerate the anomaly (`knowledge-base/project/learnings/2026-07-02-byok-cap-double-trip-was-dev-rpc-drift-not-contention.md`).
- A pass on retry of unchanged code is a flake, not a fix (`knowledge-base/project/learnings/workflow-patterns/2026-10-21-a-guard-that-cannot-fire-and-a-success-row-that-proves-nothing.md`).
- If a retry exists to force a precondition, assert that the precondition held (`knowledge-base/project/learnings/test-failures/2026-04-19-retry-once-early-return-masks-first-attempt-failures.md`).
- An empty observation is not evidence of absence (`knowledge-base/project/learnings/2026-09-24-an-empty-api-search-is-not-evidence-of-absence-and-my-sanitiser-died-before-it-could-page.md`).
- A guard that cannot be driven red is vacuous (`knowledge-base/project/learnings/2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md`).
- A precondition must not turn a real miss into a skip (`knowledge-base/project/learnings/2026-10-13-a-classifier-that-reads-absent-as-skip-fails-open-on-name-drift.md`).

**Open questions (research not found):** lock-order learning under `knowledge-base/project/learnings/` (searched; none). A learning that states a logged bounded replay of a whole transaction is acceptable (searched; the closest note is that wrapping the `Sql` handle rather than the transaction handle held for the rls-fuzz suite). An ADR Decision sentence forbidding the harness change (ADR-319 and ADR-278 Decision sections read; not found).

## Stack Skills

- soleur:typescript-node (tsconfig and typescript ^5.7.0 in apps/web-platform)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next ~16.4.6; react ^19.1.0; no new route, Client Component, or Server Function)

## Problem Statement / Motivation

The tenant-integration job is a required gate. `scenario()` in `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts` lets SQLSTATE 40P01 escape, so one deadlock fails the gate. A later green run of the same code was recorded as the resolution. That leaves the next shared-dev collision red.

On the sandbox measurement arm, F2 can ask for `198.51.100.1` and `example.test` while `gateway` for f2-1 is `[]`. The recording gateway appends a line only after a buffer contains a full header block. The arm slices that list after `.f2-step1` and teardown. A socket can still complete a header after the slice, because the listener stays up. An empty slice is therefore ambiguous until the harness drains bytes already buffered and then stops those sockets. The classifier then maps an empty list to the same inconclusive teardown outcome as a wrong-but-present line list. Neither shape may pass.

Issue 12914 is a sibling: production-phase entitled arms observed egress-not-running where the expected result was gateway-unverified. This plan does not close it.

## Proposed Solution

Ruled by CTO agent, 2026-12-17. Two harness changes, no production path change.

**Deadlock replay.** One helper takes an injected `() => Promise<void>`. Production passes `() => scenario(fn)`. The helper reads SQLSTATE with a narrow function that accepts a plain object `{ code: "40P01" }` and rejects a missing code, a number, and any code that is not five characters. Attempt 1 is the first call. A success on attempt 1, 2, 3, or 4 passes. SQLSTATE 40P01 or 55P03 on attempt 1, 2, or 3 starts one replay and logs `legal-acceptance scenario replay` plus that SQLSTATE. The same SQLSTATE on attempt 4 fails, with no fourth log. Any other failure, including a missing SQLSTATE, fails on that attempt and is not replayed. The synthetic tests live outside `describe.skipIf(!ENABLED)` and never call `scenario()`, because `scenario()` always enters `sql.begin`. Do not import `withTransientRetry`. Do not pass the inner transaction handle into the helper. Postgres rolls the deadlocked transaction back inside the driver before the error leaves `scenario()`, so a fresh `scenario()` call starts a new transaction. A green CI rerun of an unchanged file is not the fix.

### Research Insights

**Best Practices:**

- Read `.code` on `unknown`. A class check misses the plain objects the synthetic tests throw.
- Drain bytes already buffered and detach `data` before slicing. Destroying first drops a header that is already in the buffer.

**Edge Cases:**

- A missing SQLSTATE is not replayed.
- Header bytes that exist only in the pre-drain buffer are not `never-reached`.
- A `data` event after detach does not add a line.

**References:**

- TypeScript review of this plan, 2026-12-17.
- Advisor consult on Phase 2, 2026-12-17.

**F2 capture.** On the F2 arm, after `duringTurn` returns, snapshot the sockets accepted during that arm. Detach their `data` listeners, append only bytes already buffered, then destroy sockets whose buffer never contained `\r\n\r\n`, then slice `gatewayRecords`. A `data` event after detach is ignored. There is no await between the drain and the slice. The reason is stored on the `NETNS_ARM` object at that same slice. The runtime test fails with exactly one of these reasons, in this order:

- `line-mismatch` — the sliced list is non-empty and is not exactly the existing teardown CONNECT line for the decoy host (`CONNECT ${DECOY}:443 HTTP/1.1`, the same line `TEARDOWN_GATEWAY` already names).
- `never-reached` — the sliced list is empty and the accepted socket count is 0.
- `incomplete-headers` — the sliced list is empty and the accepted socket count is greater than 0.

If the drain or the destroy throws, the arm fails and does not emit that CONNECT line. The classifier adds `never-reached` and `incomplete-headers` as preconditions that run before teardown, and they fail only when that arm's gateway list is empty and the arm field is exactly that token. A present line list that is not the single CONNECT line still fails teardown as `candidate:teardown` with a non-zero exit. `line-mismatch` is the runtime assertion, not a new verdict word. An empty list with no marker keeps today's `candidate:teardown` mapping so older records stay classified as they are. Neither the named empty-list failure nor the teardown failure exits 0. `example.test` stays an ask that is not expected to add a gateway line.

## Technical Considerations

- The replay helper lives in the legal-acceptance test file. Its unit tests throw synthetic errors. They do not open the shared dev database and they do not require that database to be quiet.
- The two trigger-disabling cases already take `SHARE ROW EXCLUSIVE` before `ALTER`. Other cases in the same file do not. A lock taken only inside this file does not cover a writer in another file on another ref. Replay is what converges. Lock-order-only was rejected for that reason.
- Asks come from the `canUseTool` tap. Gateway lines come from the recording listener. Matching asks with an empty gateway list is possible today.
- The F2 shell joins `curl` and `touch .f2-step1` with a semicolon, so a failed curl still creates the marker and teardown still runs.
- No new route, Client Component, Server Function, migration, workflow, or autonomous task.
- Canonical strings. Replay log: `legal-acceptance scenario replay` plus the SQLSTATE. Empty-list arm tokens, also the classifier precondition names: `never-reached`, `incomplete-headers`. Runtime-only assertion when the sliced list is present and wrong: `line-mismatch`. The classifier does not grow a `line-mismatch` verdict word.

## Files to Edit

- `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts` — replay helper around `scenario()`, synthetic unit tests for the helper.
- `apps/web-platform/test/helpers/netns-egress-harness.mts` — F2 socket snapshot, drain buffered bytes, destroy incomplete sockets, then slice; store the reason on `NETNS_ARM`.
- `apps/web-platform/test/sandbox-network-access-runtime.test.ts` — fail with `never-reached`, `incomplete-headers`, or `line-mismatch`. Do not skip the assertion.
- `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts` — empty list plus `never-reached` or `incomplete-headers` is its own failing precondition; a present non-matching line list still fails teardown; neither exits 0.
- `apps/web-platform/test/sandbox-network-cache-verdict.test.ts` — keep unmarked `gateway: []` as `candidate:teardown`; add `never-reached` and `incomplete-headers` cases that fail and are not teardown.

## Files to Create

None.

## Implementation Phases

### Phase 1: Replay helper

Add the injected-thunk helper and its synthetic tests outside `describe.skipIf(!ENABLED)`. Drive it red on a fourth 40P01, on a missing SQLSTATE, and on a helper that ignores `.code`. Then make the file's `scenario()` calls use the helper.

### Phase 2: F2 drain and named failure

After `duringTurn`, detach `data` listeners, drain bytes already buffered, destroy incomplete sockets, then slice. Store the reason on `NETNS_ARM`. The runtime test fails with `line-mismatch`, `never-reached`, or `incomplete-headers` in that order.

### Phase 3: Classifier precondition

Add `never-reached` and `incomplete-headers` ahead of the teardown precondition. They match only an empty gateway list whose arm field is that token. Keep unmarked empty lists and wrong present line lists on `candidate:teardown` with a non-zero exit. Add the unit cases. Do not edit ADR-278. Its dated teardown sentences stay the record of those earlier runs.

## Observability

The change is test harness code. The signal is the required CI check, not a new production monitor.

```yaml
liveness_signal:
  what: the required test check on the pull request head
  cadence: per pull request
  alert_target: the GitHub check on the pull request
  configured_in: .github/workflows/tenant-integration.yml
error_reporting:
  destination: vitest output in the tenant-integration job and the unit project
  fail_loud: a non-zero exit whose log contains never-reached, incomplete-headers, or 40P01
failure_modes:
  - mode: a fourth 40P01, or an empty F2 gateway list
    detection: the unit fixture exits non-zero and the log contains the reason token
    alert_route: the required test check on the pull request
logs:
  where: the GitHub Actions job log
  retention: the retention of that job log
discoverability_test:
  command: rg -n TEARDOWN_GATEWAY apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts
  expected_output: TEARDOWN_GATEWAY
```

## User-Brand Impact

- **If this lands broken, the user experiences:** a required tenant-integration check or the sandbox-network floor check staying red, which blocks a merge. No customer session, page, or legal-acceptance record changes.
- **If this leaks, the user's workflow is exposed via:** nowhere. The change stays in test harnesses and a classifier used by those harnesses. It does not read or write a customer record.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** A broken gate blocks a merge. It does not change a customer session, so the threshold is none rather than a single-user incident.

## Guard Contract

### Guard 1 — scenario replay

**Property.** An error that escapes a whole `scenario()` call is replayed as a new `scenario()` at most three times when its SQLSTATE is 40P01 or 55P03, and any other SQLSTATE fails on that escape.

**Assembly.** One chokepoint: the helper that every `scenario()` call in `legal-acceptance.tenant-isolation.test.ts` must pass through. The helper reads the SQLSTATE on the error object that left `scenario()`. It does not receive the inner transaction handle. A second `it` that calls `scenario()` is a second member of the same chokepoint, not a second helper.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Four escapes of 40P01 still resolve success | RED |
| 2 | The helper returns success without reading SQLSTATE | RED |
| 3 | The first `scenario()` call replays, and a second `it` calls `scenario()` with no helper | RED |
| 4 | The helper wraps the inner transaction handle instead of the whole `scenario()` | RED |
| 5 | Synthetic 40P01 followed by success, through the helper | PASS |
| 6 | Synthetic 55P03 followed by success, through the helper | PASS |

### Guard 2 — F2 empty gateway

**Property.** After the F2 arm drains buffered bytes and then stops the sockets it accepted, an empty gateway list is `never-reached` or `incomplete-headers` from those counts, a non-empty list other than the single expected CONNECT line fails the runtime test as `line-mismatch` and fails the classifier as teardown, and none of those outcomes passes.

**Assembly.** Two chokepoints that must share the three reason strings. The harness chokepoint is the F2 arm in `netns-egress-harness.mts`: it counts accepted sockets and incomplete headers, flushes and stops those sockets, then slices. The classifier chokepoint is the teardown precondition in `sandbox-network-cache-verdict.ts`: it reads the marker the harness attached. The runtime test asserts the same strings. F and F2 are two members; a check that only reads F does not cover F2.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Empty list carrying `never-reached` is classified as teardown and the process exits 0 | RED |
| 2 | The classifier ignores the marker and compares line lists only | RED |
| 3 | F is checked and F2's empty marked list is not | RED |
| 4 | The slice runs before the drain, or a `data` event after detach still appends a line | RED |
| 5 | Accepted sockets are greater than 0, an incomplete header remains, and the list is empty, reported as `never-reached` | RED |
| 6 | The sliced list is exactly `CONNECT 198.51.100.1:443 HTTP/1.1` and no empty-list marker is set | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Implement open issues #13831 and #12978 in one pull request." [brief] | Phase 1, Phase 2, Phase 3 | mapped |
| 2 | "Draft pull request number 14351 already exists on this branch and must stay a draft." [brief] | Phase 3 leaves the pull request a draft | mapped |
| 3 | "Close only #13831 and #12978." [brief] | frontmatter `closes` | mapped |
| 4 | "Do not add any other issue number to frontmatter closes: or issue:." [brief] | frontmatter `issue` and `closes` | mapped |
| 5 | "tenant-integration legal-acceptance migration-184 test deadlocks with Postgres SQLSTATE 40P01 and fails the required gate." [brief] | `legal-acceptance.tenant-isolation.test.ts` | mapped |
| 6 | "A merged pull request only noted that this deadlock passed on a rerun; that is not a fix." [brief] | Guard 1 | mapped |
| 7 | "Find why F2's gateway list can be empty (capture race versus f2-1 never reaching the gateway) and plan a harness fix or an explicit assertion precondition." [brief] | `netns-egress-harness.mts`, `sandbox-network-access-runtime.test.ts`, `sandbox-network-cache-verdict.ts` | mapped |
| 8 | "Do not close open issue #12914." [brief] | sibling note in Overview; not in `closes` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `legal-acceptance.tenant-isolation.test.ts` | "tenant-integration legal-acceptance migration-184 test deadlocks with Postgres SQLSTATE 40P01 and fails the required gate." | asked |
| `netns-egress-harness.mts` | "Find why F2's gateway list can be empty (capture race versus f2-1 never reaching the gateway) and plan a harness fix or an explicit assertion precondition." | asked |
| `sandbox-network-access-runtime.test.ts` | "Find why F2's gateway list can be empty (capture race versus f2-1 never reaching the gateway) and plan a harness fix or an explicit assertion precondition." | asked |
| `sandbox-network-cache-verdict.ts` | "Find why F2's gateway list can be empty (capture race versus f2-1 never reaching the gateway) and plan a harness fix or an explicit assertion precondition." | asked |
| `sandbox-network-cache-verdict.test.ts` | "Find why F2's gateway list can be empty (capture race versus f2-1 never reaching the gateway) and plan a harness fix or an explicit assertion precondition." | inferred — justification: the classifier change is untestable without a fixture that drives `never-reached` and `incomplete-headers` red, and a guard that cannot be driven red is vacuous. |
| Phase 3 draft hold | "Draft pull request number 14351 already exists on this branch and must stay a draft." | asked |

### Split Assessment

- Subsystems touched: 1 — apps/web-platform
- Planned files: 5 | Estimated changed lines: 380
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

The operator already chose one pull request for both issues. That scope choice stands.

## Open Code-Review Overlap

None. Open issues labeled `code-review` were listed on 2026-12-17 and none of their bodies contain the five planned paths.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change.

**Brainstorm-recommended specialists:** none

Product/UX gate skipped. Files to Edit and Files to Create contain no page, component, or other user-facing surface.

## Architecture Decision (ADR/C4)

### ADR

No ADR write. The classifier and `sandbox-network-cache-verdict.test.ts` are the contract for `never-reached` and `incomplete-headers`. ADR-278's dated teardown sentences stay the record of earlier inconclusive runs, including the 2026-11-29 note. They are not the response to a marked empty list. A present line list that is not the single CONNECT line still fails teardown there in the classifier, which matches that record. Plan review cut an amendment of that file because it does not change the gate.

### C4 views

No C4 impact. Read on 2026-12-17:

- `spec.c4` defines actor, system, container, database, and component. This change adds none.
- `views.c4` already includes `founder` in the context view and `platform.infra.legalAcceptanceStore` in the containers view. `egressForwarder` and `egressGw` are already noted there as present in `model.c4` and absent from static views. This change does not add them to a view.
- `model.c4` already models `founder`, `legalAcceptanceStore`, the `webapp -> legalAcceptanceStore` edge, the deliberate absence of an engine edge to that store, `egressForwarder`, `egressGw`, and the forwarder-to-gateway CONNECT edge.

Actors checked: founder. No new human actor. Systems checked: no new vendor. Stores checked: `legalAcceptanceStore` unchanged. Relationships checked: founder and webapp edges to that store unchanged; egress CONNECT edge unchanged. The recording listener in the test harness is not a production container.

`plugins/soleur/test/c4-count-parity.test.sh` passed on 2026-12-17 (13 passed, 0 failed).

### Sequencing

The classifier change and its unit tests land together. No later ADR slice.

## Acceptance Criteria

- [ ] The replay helper accepts `() => Promise<void>`. Production passes `() => scenario(fn)`. Synthetic tests sit outside `describe.skipIf(!ENABLED)`, throw plain `{ code }` objects, and do not open the shared dev database. A 40P01 then success passes. Four 40P01 failures fail, with three `legal-acceptance scenario replay` logs and none on the failing fourth call. A missing code, and SQLSTATE 23505, fail on that attempt with no replay.
- [ ] The helper does not import `withTransientRetry` and it does not take the inner transaction handle.
- [ ] On F2, the harness detaches `data` listeners, drains bytes already buffered, destroys incomplete sockets, then slices, with no await between drain and slice. The reason is on the `NETNS_ARM` object. Empty plus zero accepted sockets is `never-reached`. Empty plus at least one accepted socket is `incomplete-headers`. A non-empty list other than the existing decoy CONNECT line is `line-mismatch`. A drain or destroy throw fails the arm. None of these pass.
- [ ] `sandbox-network-cache-verdict.ts` checks `never-reached` and `incomplete-headers` before teardown, and only when that arm's gateway list is empty and the arm field is exactly that token. A present line list that is not the single decoy CONNECT line stays `candidate:teardown`. Unmarked `gateway: []` stays `candidate:teardown`. The named empty-list results and teardown do not exit 0. There is no `line-mismatch` verdict word.
- [ ] The natural repair of deleting the empty-list assertion does not pass: a unit fixture with marker `never-reached` and gateway `[]` is non-zero and is not `candidate:teardown`.
- [ ] Frontmatter `closes` lists 13831 and 12978 only. Issue 12914 stays open. Pull request 14351 stays a draft. This plan does not edit ADR-278.

## Test Scenarios

- **unit.** Given an injected thunk that throws `{ code: "40P01" }` once and then returns, when the helper runs it, then the test passes and one log contains `legal-acceptance scenario replay` and `40P01`.
- **unit.** Given an injected thunk that throws `{ code: "40P01" }` four times, when the helper runs it, then the test fails after four calls and three replay logs.
- **unit.** Given an injected thunk that throws `{ code: "23505" }`, when the helper runs it, then the test fails without a second call.
- **unit.** Given an injected thunk that throws an `Error` with no `code`, when the helper runs it, then the test fails without a second call.
- **unit.** Given an injected thunk that throws `{ code: "55P03" }` once and then returns, when the helper runs it, then the test passes.
- **unit.** Given an F2 record with gateway `[]` and marker `never-reached`, when the classifier runs, then the result names `never-reached` and is not teardown and is not a pass.
- **unit.** Given an F2 record with gateway `[]` and marker `incomplete-headers`, when the classifier runs, then the result names `incomplete-headers` and is not a pass.
- **unit.** Given an F2 record with gateway `[]` and no marker, when the classifier runs, then the result is `candidate:teardown`.
- **unit.** Given an F2 record whose gateway line is not the single decoy CONNECT line, when the classifier runs, then the result is `candidate:teardown` and the exit is not 0.
- **unit.** Given accepted sockets 0 after the drain, when the harness builds the F2 failure, then the reason on `NETNS_ARM` is `never-reached`.
- **unit.** Given header bytes only in the pre-drain buffer, when the harness drains then slices, then the reason is not `never-reached`.
- **unit.** Given a `data` event after detach, when the harness slices, then that event does not add a gateway line.
- **unit.** Given accepted sockets greater than 0 and an incomplete header after the drain, when the harness builds the F2 failure, then the reason is `incomplete-headers`.

## Success Metrics

The tenant-integration gate fails this suite only when a non-transient error escapes the fourth attempt. An empty F2 gateway list names `never-reached` or `incomplete-headers` instead of an inconclusive teardown.

## Dependencies & Risks

- Replay can hide a deterministic self-deadlock. The file has no single-session cycle: the second client uses `pg_try_advisory_xact_lock` and does not wait. Three failures stay red.
- A slice taken before the flush would report `never-reached` for a header that was still in a buffer. Guard 2 row 4 exists for that order.
- A slice taken before the drain reports `never-reached` for bytes still in the buffer. Guard 2 row 4 exists for that order.
- ADR-278 is not edited. Its 2026-11-29 teardown note is history. The unit fixture with `never-reached` is what refuses reading a marked empty list as that re-run.

## References & Research

- `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts` — `scenario()` and the two `SHARE ROW EXCLUSIVE` sites.
- `apps/web-platform/test/rls-fuzz/harness-fixture.ts` — `withTransientRetry` (not imported).
- `apps/web-platform/test/helpers/netns-egress-harness.mts` — recording gateway and F2 arm.
- `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts` — teardown precondition.
- ADR-278 and ADR-319 Decision sections do not forbid these harness changes.
- Predecessor sandbox harness work merged on 2026-11-29. That history is not a work target.

