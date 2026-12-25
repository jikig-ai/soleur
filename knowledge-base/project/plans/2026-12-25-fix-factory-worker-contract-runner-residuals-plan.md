---
title: "fix(factory): Worker, contract and runner residuals before Apply 0"
type: fix
date: 2026-12-25
slug: fix-factory-worker-contract-runner-residuals
branch: feat-one-shot-14460-worker-runner-residuals
issue: 14460
closes: none
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix(factory): Worker, contract and runner residuals before Apply 0

## Overview

Second PR of the ADR-352 factory-runner batch. It fixes the Worker, shared-contract and runner items that review of
#14442 and #14561 left open, and adds the missing guard rows. It merges before Apply 0. DI-4 is a hard gate at A3, and
the runner code is pinned by commit at A2.

Ref #14460 and Ref #14501. Both issues stay open after this PR, so the PR body never says "Closes".

Spec lacks valid `lane:` (there is no spec.md): defaulted to `cross-domain` (TR2 fail-closed).

**Holds (#14503).** Prepare and verify only: no `terraform apply`, no plan against real state, no Hetzner resource, no
Doppler secret read. No task here needs one of them. This PR does not edit `runner-apply.sh`,
`runner-scripts.test.sh` or any `.tf` file.

## Item map

This table is the authority for each item. The Test Scenarios table names, for every row, the single edit that must turn it red.

| Item | Change | Where | Rows |
|---|---|---|---|
| DI-4 | An acknowledged receipt is not replaced by an unacknowledged one of the same erasure cycle; conditional put | `compounding-pipeline.ts`, `cf-adapters.ts`, `runner-purge-workflow.ts` | T1 to T7 |
| DI-5 | One temp-then-rename writer for objects, ref, `HEAD` and `config` | `engine/git-objects.ts` | T8 to T11 |
| PERF-1 | At most 8 callback sends at once, FIFO | `callbacks.ts` | T12 to T16 |
| PERF-1r backoff | The backoff ceiling counts from stage completion, not from this process's first failure | `callbacks.ts` | T17, T18 |
| PERF-1r logs | Retry lines are counted per reason | `callbacks.ts` | T19 |
| S-01 | The verifier refuses control characters and separators in method, path and domain | `contract/canonical-hmac.ts` | T20 |
| A1 | The import scan is a function with a mutation self-test | `log-allowlist.test.ts` | Guard 1 |
| A5 | One privacy-domain golden vector, checked through web-platform's public function | fixture JSON, four test files | Guard 2 |
| TS-2 | Node-run drivers join the tsconfig `include` | `apps/factory-runner/tsconfig.json` | Guard 3 |
| CV4-1 | Parity literals compared as whole lines | `factory-orchestrator-privacy.test.ts` | Guard 4 |
| GH-5 | No table change; rows already exist (see below) | none | existing `scripts-shard-manifest.test.sh` |
| Bundles | `dist/index.js` and `dist/dispatch-sink.js` rebuilt from source | `worker/dist/` | existing parity test in `gate2-hardening.test.ts` |

## Research Insights

**Premise Validation.** Every claim in the issues was checked against the code on this branch (2026-12-25).

- DI-4, DI-5, PERF-1, PERF-1r, S-01, A5, TS-2 and CV4-1 hold as written.
- A1: the scan exists (the issue's own correction says so). It has no self-test. It also misses `import "x"`,
  template-literal `import()` and `require(`.
- GH-5: partly stale. #14442 already added rows for the three shell suites, each `1740 floor`.
- DI-5: the issue says a half-written object "survives a retry". `workspaceDirFor` names a directory per attempt and
  `runStage` removes it in `finally`, so this needs a rewrite of the same directory inside one attempt, or a failed
  removal. Severity is low; the fix stays in scope.
- No runner bundle exists: the runner runs from source.
- The linked PRs #14442 and #14561 are merged predecessors. No other open PR touches these apps.

**Property List.**

1. An acknowledged purge stays recorded as acknowledged for its erasure cycle; a new cycle is never hidden by an old receipt.
2. A git object, ref, `HEAD` or `config` file is either complete or absent, and a bad one is replaced on rewrite.
3. A backlog of pending callbacks never opens more than a fixed number of connections at once.
4. A restart does not start a new 15-minute fast-retry window for a callback that was already old.
5. A fault that alternates between reasons does not log every retry.
6. No verifier accepts a canonical field that contains a separator.
7. A forbidden import in runner `src` fails the suite, and the suite proves it.
8. web-platform's privacy signature equals an openssl-generated value from the shared vectors.
9. Every file that Node runs directly is type-checked.
10. A commented-out copy of a parity literal does not satisfy the parity test.
11. When the purge event and the stored receipt differ, the event says so.

**Cut List.**

- A failing-since column in the SQLite store, and a seed option passed by recovery (for 4): `completedMs` is on the row
  that `deliver()` already reads.
- A read-decide-put loop (for 1): the Workflow step already retries.
- `maxSockets` on the HTTPS agent instead of slots (for 3): the wait would come after signing and use up the 30 s send
  timeout, and the row and deadline would not be read again after it.
- A `TypeError` in the canonical builder (for 6): the verifier check is complete on its own.
- A second privacy vector (for 8): both routes sign through one function.
- The mount-check log in `server.ts` (for 5): same shape, but it needs one `lstat` to switch between two error codes,
  and each line reports a real outage. Left as is; the PR body says so.
- `fsync` in the git writer (for 2): the workspace is a container tmpfs, so nothing survives a crash.
- A new generator mode or a repo-wide duration regeneration (GH-5): it changes no bound for these suites.
- A TypeScript parser for the import scan (for 7): the threat is accidental regression, which a small lexical rule covers.
- An import of `contract/` from web-platform (for 8): excluded by the issue; the JSON is read by path.

**Measurements (2026-12-25, this machine, `CPUQuota=200%`, `MemoryMax=4G`).**

| Suite | Local | CI `merge_group` median, last 5 runs |
|---|---|---|
| `bun test apps/factory-runner/` | 5.8 s, 199 pass | no row |
| `bun test apps/factory-orchestrator/worker/` | 2.8 s, 504 pass | no row |
| `apps/factory-runner/node24` | 4.8 s | 6.3 s |
| `apps/factory-runner/host/host.test.sh` | 45.7 s | 8.2 s |
| `runner-scripts.test.sh` | 465.6 s, 492 pass (other suites running) | 49.7 s |

CI run ids: 51807096538, 51811398841, 51816113866, 51821778827, 51834174175.

**External facts.**

- R2 `put()` with `onlyIf` returns `null` when the precondition fails; writes are strongly consistent
  (<https://developers.cloudflare.com/r2/api/workers/workers-api-reference/>).
- `etagDoesNotMatch: "*"` is a wildcard in the object form, and quoted etags throw. The CTO read this in the workerd
  source through a page summary. It has not been run against live R2.
- A Workflow step with no retry config gets 5 retries, 10 s apart with exponential backoff, and a 10 minute timeout
  (Cloudflare "Sleeping and retrying"; read by the CTO).
- Partial writes, probed in Bun and Node with SIGXFSZ ignored: 64 KiB of random bytes under `ulimit -f 4` throws `EFBIG`
  and leaves 4096 bytes. Repeated bytes deflate to 85 bytes and succeed. A 41-byte ref needs `ulimit -f 0`, which leaves
  a 0-byte file after an in-place write.
- `tsc` passes on the runner tsconfig with both Node drivers added.

**Learnings that apply** (`knowledge-base/project/learnings/`).

- `2026-12-23-i-reverted-five-fixes-in-one-mutant-and-the-row-that-pinned-nothing-looked-covered.md`: one mutant per
  edit, and both kinds (old value, deleted line).
- `2026-12-22-a-guard-with-no-threat-model-grew-an-evasion-list-every-round.md`: write the threat model first, and give
  every fixture family an unmodified control row.
- `2026-12-14-atomic-tempfiles-must-avoid-watched-globs-and-shared-log-dirs-need-local-receipts.md`: a temp file must
  not sit where a reader lists entries. `refs/heads/` is such a place.
- `test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md`: move the fixtures too.

**Rulings.** Eleven technical questions went to the CTO in one batch. Plan review reopened six of them, and five changed.
The rulings are in
`knowledge-base/project/specs/feat-one-shot-14460-worker-runner-residuals/decision-challenges.md`.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| GH-5: missing rows fall back to MEMBER_TIMEOUT | Rows exist as `floor`. `branch_bound` computes `min(900, max(300, 1.5 or 3 x measured))`, so a measured row still gives 300 s | No table change; record the reason on #14460; one line on #14501 |
| "any runner bundle" | None exists | Rebuild the two Worker bundles only |
| A5: share the vectors | All 17 vectors use domain `soleur-factory/v1`; the privacy client uses `soleur-factory/v1/privacy` | Add one privacy vector |
| Adding vectors is a count change | `canonical-hmac-golden.test.ts` asserts one domain for every vector | Replace it with a closed set of two domains |

## Stack Skills

- `soleur:typescript-node`: load before editing the runner, the contract or the Worker.
- `soleur:nextjs-react` matches by detector (web-platform). Only one vitest file there changes, and no React code.

## Proposed Solution

### DI-4: receipt that keeps an acknowledgement

In `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`:

- `R2ObjectPort` gains `readonly etag: string`. `R2BucketPort` gains a separate method,
  `putIfUnchanged(key, value, etag: string | null): Promise<boolean>`; `null` means "only if absent". The existing `put`
  keeps its non-null result.
- A receipt parser returns `null` unless the hash matches, `result` is one of the two values, `attempts` is a
  non-negative safe integer, and `firstAt` and `lastAt` parse as dates. No cast.
- `readVerifiedTombstone` returns `erasedAtMs: number | undefined`. A missing or bad `erasedAtIso` gives `undefined` and
  does **not** make the tombstone `corrupt`, because that would change `isTenantErased`.
- `writeRunnerPurgeReceipt` reads, decides, and writes once:

```ts
// compounding-pipeline.ts
const obj = await this.bucket.get(key);
const prior = obj === null ? null : parseReceipt(await obj.text(), input.tenantIdHash);
const tombstone = await this.readVerifiedTombstone(tombstoneKey, input.tenantIdHash); // a read error throws
const cycleStartMs = tombstone.state === "valid" ? tombstone.erasedAtMs : undefined;
const sameCycle = prior !== null && cycleStartMs !== undefined && cycleStartMs <= Date.parse(prior.lastAt);
if (sameCycle && prior.result === "runner-acknowledged" && input.result === "runner-unacknowledged") return prior;
const receipt = { /* ... */ firstAt: sameCycle ? earlier(prior.firstAt, input.firstAtIso) : input.firstAtIso };
// Refused: another instance wrote in between. Throw; the step retries (platform default: 5) and reads again.
if (!(await this.bucket.putIfUnchanged(key, JSON.stringify(receipt), obj?.etag ?? null))) {
  throw new Error("runner purge receipt changed during the write");
}
return receipt;
```

- Compare `lastAt`, never `firstAt`: `firstAt` is carried forward and can belong to an earlier cycle.
- An expired but readable tombstone still names its cycle. An absent or corrupt tombstone, or a corrupt receipt, means
  the new write wins. Losing an acknowledgement is safe; hiding an unacknowledged erase is not.
- A corrupt receipt is replaced with its own etag, so a concurrent writer is not overwritten blindly.

In `cf-adapters.ts`, `adaptCfR2Bucket` maps `putIfUnchanged` to `put(key, value, { onlyIf })`, with
`{ etagMatches: etag }` or `{ etagDoesNotMatch: "*" }`, and returns `result !== null`. `CfNativeR2BucketLike.put` needs
`onlyIf` in its option type. Pass `etag`, not `httpEtag`.

In `runner-purge-workflow.ts`, `writeReceipt` is typed to return `{ readonly result: RunnerPurgeResult["result"] }`, and
the `purge-receipt` step returns only that result string. The step returned `null` before, so a replayed `null` falls
back to the instance's own result. `runner_purge_unacknowledged` still fires at `error`, with `extra.storedResult`.
`RunnerPurgeResult` stays the instance's own outcome.

### DI-5: atomic git writes

One private helper in `engine/git-objects.ts`: write to `<gitDir>/.tmp-<random>` with flag `wx`, then `renameSync` over
the target; on any error unlink the temp and rethrow. The temp name is at the gitDir root because git reads a file
under `refs/heads/` as a ref. `writeLooseObject`, `writeBranchRef` and `initGitDir` use it. The `EEXIST` swallow goes.
Modes stay as they are (`0o400` objects, `0o600` others). No `fsync` (Cut List).

### PERF-1: send slots

`callbacks.ts` gains `CALLBACK_MAX_IN_FLIGHT = 2 * ADMISSION_CAP` (8) and a small FIFO slot holder:

```ts
// callbacks.ts, top of the deliver() loop
if (signal.aborted) return;                            // a listener on an aborted signal never fires
const pending = slots.acquire(signal);                 // true | Promise<boolean>
if (pending !== true && !(await pending)) return;      // aborted while queued: owns nothing
try { /* abort, store null, row re-read, deadline, sign, send */ } finally { slots.release(); }
```

- Release comes before the backoff sleep and before `onTerminalAnswer`.
- The fast path does not `await`, so `enqueue()` still starts the delivery in the same tick.
- An aborted waiter leaves the queue and settles at once, because purge and shutdown await `done`.
- Handing a slot to a waiter removes its abort listener and keeps the in-use count. Only `finally` releases a slot, so a
  release can never happen twice.

### PERF-1r: restart and logs

- `deliver()` drops `firstFailureMs` and passes `now - (row.completedMs ?? now)` to `nextBackoffBaseMs`. The base still
  starts at 0, so the first five retries are the same as today and only later ones can pass 60 s. By the CTO's
  arithmetic an old callback gets 9 to 11 sends in the first 17 minutes after a restart, against 20 to 36 today.
  Update the `failingForMs` doc to "time since the stage completed".
- `deliver()` counts retries in a local `Map` keyed by reason, in place of `lastReason` and `retriesInRun`.
  `shouldLogRetry(n)` stays as it is: the 1st and every 20th of each reason is logged.

### S-01: canonical fields

`verifyCanonicalHmacSignature` returns `invalid_signature` when method, path or domain matches `CONTROL_OR_SEP_RE`, next
to the existing check of nonce, opKey and epoch, before any crypto. The builder does not throw; its TSDoc says that the
verifier enforces this. A clean input has exactly 8 line feeds, so a signature over a field with one more can never
match a clean request. Add the three fields to the malformed-input list in the verifier's TSDoc.

### A5: shared privacy vector

One vector, `privacy-erase-01`, joins `canonical-hmac-golden-vectors.json`, generated with the `printf | openssl` recipe
in its `_provenance`: domain `soleur-factory/v1/privacy`, direction `control-plane-to-worker`, a UUID nonce, opKey
`erase:<that same UUID>`, epoch `"0"`, body `{}`, 48-byte synthesized material (`credentialGrade: true`). Add
web-platform's test to `_provenance.purpose`.

The web-platform test reads the JSON by path, passes `nowMs`, calls `eraseFactoryTenant`, and compares the sent headers
and body with the vector. It mocks `randomUUID` of `node:crypto` with `vi.fn(actual.randomUUID)` and
`mockReturnValueOnce`, because an existing test in the file needs three real nonces. web-platform's `tsc` covers this
file, so the JSON nonce must be narrowed to the UUID type.

### GH-5

No table change. A `floor` and a `measured` row both give 300 s here. The two bun suites have no row by design: the
generator knows only the light, heavy and infra groups, and the pre-push lane never runs a `*.test.ts` file.

One real cost was found. `runner-scripts.test.sh` took 465.6 s locally, above the 300 s bound. Without a measured row,
a timeout on a host that is not overloaded is a hard red with no comparison to main. This PR does not edit that suite,
so the lane does not run it. The next PR that edits it needs the full regeneration merged first.

## Implementation Phases

Write the failing row first in every phase (`cq-write-failing-tests-before`).

1. **Contract.** S-01, then the vector with the count and domain assertions in its three consumers.
2. **Worker.** Etag support in the ports, adapter and `FakeR2Bucket`; DI-4; workflow event field; the stub in the P5
   test of `worker-runner.integration.test.ts`, which returns nothing today and would throw.
3. **Runner.** DI-5; send slots; backoff ceiling; reason counter.
4. **Guards.** A1 scan function and case table; TS-2 include and coverage row; CV4-1 whole-line compare; A5 row.
5. **Docs.** ADR-352 addendum; runbook Diagnosis step 2, the sentence and its `jq`, which prints only `.reason` today.
6. **Bundles.** `bun apps/factory-orchestrator/worker/scripts/build-worker.ts` with the Bun version in `.bun-version`
   (1.4.4), then the same with `--check`. Rebuild after any later edit to `worker/src` or `contract/`, and after a merge
   from `main`.
7. **Mutant battery.** One mutant per T row and per guard matrix row, single edits only. Record each mutant and the row
   it turned red in the PR body.

Riskiest phase: 2. It changes the only record of an Article 17 purge on the runner.

## Files to Edit

- `apps/factory-orchestrator/contract/canonical-hmac.ts`
- `apps/factory-orchestrator/contract/fixtures/canonical-hmac-golden-vectors.json`
- `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`
- `apps/factory-orchestrator/worker/src/cf-adapters.ts`
- `apps/factory-orchestrator/worker/src/runner-purge-workflow.ts`
- `apps/factory-orchestrator/worker/dist/index.js`
- `apps/factory-orchestrator/worker/dist/dispatch-sink.js`
- `apps/factory-orchestrator/worker/test/helpers.ts`
- `apps/factory-orchestrator/worker/test/runner-purge-workflow.test.ts`
- `apps/factory-orchestrator/worker/test/cf-runtime-runner-credentials.test.ts` (its bucket forwards `put(k, v)` and drops the options)
- `apps/factory-orchestrator/worker/test/canonical-hmac-contract.test.ts`
- `apps/factory-orchestrator/worker/test/canonical-hmac-golden.test.ts`
- `apps/factory-runner/src/callbacks.ts`
- `apps/factory-runner/src/engine/git-objects.ts`
- `apps/factory-runner/tsconfig.json`
- `apps/factory-runner/test/callbacks.test.ts`
- `apps/factory-runner/test/startup-recovery.test.ts`
- `apps/factory-runner/test/git-objects.test.ts`
- `apps/factory-runner/test/golden-vectors.test.ts`
- `apps/factory-runner/test/log-allowlist.test.ts` (Guards 1 and 3)
- `apps/factory-runner/test/node-runtime.driver.ts`
- `apps/factory-runner/test/worker-runner.integration.test.ts`
- `apps/web-platform/test/server/factory-orchestrator-privacy.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`
- `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`

## Files to Create

None.

## Open Code-Review Overlap

One open `code-review` issue names a path under these apps:

- #14550 (F23 heartbeat guard): **Acknowledge.** It is about `runner-scripts.test.sh`, which this PR does not edit.

#14541 (awk copies across five infra suites) names `apps/factory-orchestrator/infra`: **Acknowledge.** Infra test code,
not touched here.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly today. The runner is not provisioned and the Worker
  is the staging one with synthetic `tenant-staging-*` tenants. The first visible artifact would be a wrong purge
  receipt in the staging drill of #14327.
- **If this leaks, the user's data is exposed via:** no new path. Receipts, events and logs carry only
  `tenantIdHash`, and `storedResult` is a two-value string.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the receipt becomes Article 17 evidence once real tenants exist, which needs
  the #14327 cutover and PA-42 going live. Until then no user can be affected.

`threshold: none, reason: staging-only surfaces with synthetic tenants, and no provisioning runs from this PR.`

## Observability

```yaml
liveness_signal:
  what: "runner_purge_acknowledged or runner_purge_unacknowledged (now with storedResult), one per purge Workflow instance"
  cadence: "per tenant erasure"
  alert_target: "none before the #14327 cutover; its precondition (viii) owns the alert"
  configured_in: "apps/factory-orchestrator/worker/src/runner-purge-workflow.ts"
error_reporting:
  destination: "Worker: Cloudflare Workers Logs through telemetry.ts. Runner: allowlisted JSON lines shipped by Vector to the Better Stack source soleur-factory-runner-stg"
  fail_loud: "runner_purge_unacknowledged at error level, reason purge_workflow_threw when the receipt write still fails after the step retries"
failure_modes:
  - mode: "an instance gives up while an earlier one was acknowledged"
    detection: "runner_purge_unacknowledged with storedResult=runner-acknowledged"
    alert_route: "#14327 precondition (viii) alert; the field separates it from a real missing acknowledgement"
  - mode: "the conditional put never succeeds"
    detection: "runner_purge_unacknowledged with reason=purge_workflow_threw from the final catch"
    alert_route: "#14327 precondition (viii) alert"
  - mode: "a callback backlog waits for a send slot until its deadline"
    detection: "callback_abandoned with reason=deadline_passed, opKey and runId"
    alert_route: "Better Stack alert on callback_abandoned added by the post-A1 alerts PR"
  - mode: "a persistent or alternating callback fault"
    detection: "callback_retry on the 1st and every 20th occurrence of each reason"
    alert_route: "none on its own; callback_abandoned is alerted once the post-A1 alerts PR adds that alert"
logs:
  where: "Cloudflare Workers Logs (Worker); Better Stack source soleur-factory-runner-stg (runner)"
  retention: "Cloudflare and Better Stack plan retention"
discoverability_test:
  command: grep -o -m1 storedResult apps/factory-orchestrator/worker/dist/index.js
  expected_output: "storedResult"
```

No host exists yet, so the probe checks that the committed deployable bundle carries the field.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352 with one short addendum, "Addendum — 2026-12-25 (#14460): receipt, callback cap and canonical fields":

1. **Amends A10.** An acknowledged receipt stands within its erasure cycle (`erasedAtIso <= lastAt`), receipt writes
   are conditional, and `runner_purge_unacknowledged` can fire while the receipt reads `runner-acknowledged`.
2. **Amends A5 (D5 callbacks).** At most 8 sends at once, and the escalation past 60 s counts from stage completion, so a
   restart does not restart the 15-minute window.
3. **Amends D4.** The verifier refuses control characters and separators in method, path and domain. The shared fixture
   has 18 vectors (8 primitive, 10 credential-grade), and web-platform's test is a third consumer.

Correct Diagnosis step 2 of `adr-344-factory-runner-tunnel-cutover.md`: the receipt reads
`result=runner-unacknowledged` unless an earlier instance of the same erasure was acknowledged; `storedResult` says which.

### C4 views

No C4 change. All three model files were checked for this plan's actors, systems, stores and edges:

- External actors: none involved (no founder, correspondent or contributor interaction changes).
- External systems: `cloudflare`, `betterstack` and `doppler` edges of the factory containers stay as described.
- Containers and stores: `factoryOrchestrator`, `factoryRunner`, `factoryArtifactStore`, `factoryStateStore` and
  `factoryRunnerStateStore` exist in `model.c4` and are included in `views.c4`. `spec.c4` needs no new kind.
- Relationships: `factoryOrchestrator -> factoryArtifactStore`, `-> factoryRunner` and
  `factoryRunner -> factoryOrchestrator` keep their technology and direction. No description states a cap or a
  receipt rule. No count in the edge prose changes, so `plugins/soleur/test/c4-count-parity.test.sh` is unaffected.

## Encryption Posture

No new store, connection or algorithm. HMAC-SHA-256 with 256-bit output stays (`symmetric-256-grover-safe`). S-01 only
narrows which inputs are signed. Existing ledger rows cover the callback and privacy connections, and none cites a line
this PR moves.

## GDPR / Compliance

The canonical path regex does not match, and no trigger (a) to (d) fires. The change makes erasure evidence more
accurate and adds no personal data: the receipt keeps its five fields. The Article 30 comment has its own PR (ruling of
2026-12-22).

## Guard Contract

Threat model for all four guards: accidental regression by a normal edit. Deliberate evasion is a review matter.

### Guard 1 — runner import boundary (A1)

**Property.** Every module specifier in `apps/factory-runner/src` is `node:*` except `node:child_process`, a `.ts` file
inside `src`, or a direct `.ts` file of `apps/factory-orchestrator/contract/`.

**Assembly.** All `.ts` and `.d.ts` files under `src`, reached through one `walk()`. All specifier forms, reached
through one function `importOffenders(file, text)`: `import/export ... from`, side-effect `import "x"` and `import(...)`.
An `import(` whose argument is not a plain quoted literal, and any `require(` or `createRequire(`, is an offender. The
real tree and the case table go through the same function.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Case imports `node:child_process` | RED |
| 2 | Case imports a bare package; case imports a relative path outside both roots (Worker `src`) | RED |
| 3 | One case per spelling: side-effect, re-export, quoted dynamic, template-literal dynamic, `require(`, `createRequire(` | RED |
| 4 | A forbidden import follows a compliant one in the same text | RED |
| 5 | `walk()` returns nothing, or the function stops counting | RED on the existing file and import count floors |

**Harness rows.** Must pass: a compliant text, a multi-line import, a `node:` subpath, and the quoted type import in
`src/types/web-globals.d.ts`. A function that always returns an empty list turns rows 1 to 4 red.

**Remediation fork.** A dependency-cruiser rule would add a dependency to a zero-dependency package (NFR-1). A lexical
rule that refuses unquoted `import(` closes the open-ended part. Residual: a specifier built at run time by other means.
Stop rule: no further spelling is added without a real edit that used it.

### Guard 2 — privacy HMAC equals the shared vector (A5)

**Property.** The signature that web-platform sends for an erase equals the openssl value of the shared vector.

**Assembly.** `postSignedPrivacyRequest` is the one signing path for both public functions, and it is reached here through
`eraseFactoryTenant`. The vectors with domain `soleur-factory/v1/privacy`, selected by filter and required to be exactly
the one known id.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Swap two fields, change the joiner or drop the epoch in `signPrivacyRequest` | RED |
| 2 | Change the domain or direction constant in web-platform | RED |
| 3 | Remove the privacy vector, or rename its id | RED here and in the count floors |
| 4 | Corrupt only the vector's `expectedHex` | RED in all three suites |

**Harness rows.** The test asserts one fetch call and one mocked `randomUUID` call, so a request that never ran is red.
The Worker's domain assertion becomes a closed set of two domains; a third domain is red.

**Anchor.** The expected value comes from openssl. The Worker suite, the runner suite and the Node 24 driver check the
same file against their own implementation, so an edit to the vector alone cannot pass. If either privacy route ever
gets its own signing code, the export vector is added.

### Guard 3 — Node-run test files are type-checked (TS-2)

**Property.** Every TypeScript file under `apps/factory-runner/test` that is not a `*.test.ts` file or a shared helper is
listed in the tsconfig `include`.

**Assembly.** The directory listing of `test/`, minus `*.test.ts`, `helpers.ts` and `no-network.ts`, compared for
equality with the `test/` entries of `include`. Both drivers are listed by name, so a new one is red until it is added.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Set `include` back to `["src"]` | RED |
| 2 | Drop only `test/store.node-check.ts` | RED |
| 3 | Add a second driver file to the listing passed to the check | RED |

**Harness rows.** The equality is against a non-empty listing, so an empty listing is red. CI already runs `tsc` on this
config (`.github/workflows/ci.yml`), which is what uses the wider `include`.

### Guard 4 — whole-line parity literals (CV4-1)

**Property.** The live declaration of each shared constant, not a comment, equals web-platform's value.

**Assembly.** Three assertions in the cross-package parity test: `SEGMENT_ID_RE` in `contract/runner-wire.ts`, and
`PRIVACY_HMAC_DOMAIN` and `direction:` in `worker/src/index.ts`. All go through one helper that compares whole trimmed
lines (`lines(src)` contains the exact line). This is stricter than the anchored regex in the issue and needs no
escaping.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Source text where the right `SEGMENT_ID_RE` line is commented out and the live line is looser | RED |
| 2 | The same for `PRIVACY_HMAC_DOMAIN`, and for the `direction:` line | RED |
| 3 | The helper goes back to a substring match | RED on the self-check |

**Harness rows.** The self-check feeds edited copies of the real files' text to the same helper, plus the unmodified
text, which must pass.

## Test Scenarios

"Regression" rows pass on today's code. They stop an over-correction, and their mutant is an edit to the new code.

| Row | Given / when / then | Mutant that turns it red |
|---|---|---|
| T1 | One instance is acknowledged, a later one of the same cycle gives up: the receipt is unchanged byte for byte, the event fires with `storedResult=runner-acknowledged`, and the instance result is `runner-unacknowledged` | Remove the early return; second mutant: drop `storedResult` |
| T2 | Acknowledged in an earlier cycle, new tombstone, then unacknowledged: the new result is stored with its own `firstAt` | Compare `firstAt` with the cycle start; second mutant: always keep an acknowledgement |
| T3 | An acknowledgement lands between the read and the put: the write throws, and a second call keeps the acknowledgement | Use the plain `put` |
| T4 | Tombstone absent, corrupt, or without `erasedAtIso`: the unacknowledged write wins, and `isTenantErased` answers as before (regression) | Treat an unknown cycle as the same one; second mutant: missing `erasedAtIso` is `corrupt` |
| T5 | Receipt corrupt, one row per bad field: replaced (regression) | Send `null` in place of its etag |
| T6 | `adaptCfR2Bucket` passes `etagMatches` or `etagDoesNotMatch: "*"`, and maps `null` to `false` | Drop `onlyIf`; second mutant: always return `true` |
| T7 | A replayed `null` step result: `storedResult` is the instance's own result | Remove the fallback |
| T8 | A truncated object at the target path is replaced, and `git fsck --strict` passes | Restore the `EEXIST` swallow |
| T9 | A real partial object write: target absent, no temp file left, and a retry passes `fsck` | Write in place; second mutant: no unlink |
| T10 | A real failed ref write: the old ref is intact | Write the ref in place |
| T11 | An open descriptor on the old ref, `HEAD` and `config` still reads the complete old bytes (one assertion each) | Write that one file in place |
| T12 | Ten pending rows and a transport that hangs: 8 sends, and the 9th starts when one ends, in FIFO order; with a free slot `getOps` runs before `enqueue()` returns | Remove the cap; second mutant: last in, first out; third: `await` on the fast path |
| T13 | Eight rows in backoff hold no slot: rows 9 and 10 are sent (regression) | Release after the sleep |
| T14 | Purge of a queued delivery settles while all 8 sends still hang (regression) | Remove the waiter's abort listener |
| T15 | Abort of a sending delivery, of a just-woken waiter, and before acquire with all slots full: exactly 8 slots are usable afterwards (regression) | Skip the release on abort; second mutant: release twice; third: drop the first abort check |
| T16 | A row whose deadline passed while it waited is abandoned, not sent | Read the row before acquire |
| T17 | A real runner restart with a callback completed more than 15 min ago: the backoff passes 60 s after the doubling steps | Count from the first failure of this process |
| T18 | A dispatch re-send of an old row starts at 2 s and doubles (regression) | Start the base from the elapsed time |
| T19 | Reasons alternate 401 and 503: exactly 4 `callback_retry` lines after 60 retries | Reset the count on a reason change |
| T20 | A correct signature over a method, path or domain with LF, NUL or U+2028: the verifier returns `invalid_signature` and does not throw | Remove the check for one field (three mutants) |

Existing rows that already cover the rest: "the receipt keeps the first firstAt across re-scheduled instances", and the
60 s ceiling for a fresh callback in `callbacks.test.ts`.

Notes for the implementer:

- T3 needs a bucket wrapper that changes state between `get` and the conditional put, and `harness()` needs a bucket
  option. `FakeR2Bucket` derives its etag from the content. `FakeWorkflowRuntime` does not retry steps.
- T9 and T10 run the writer in a child process: `bash -c 'trap "" XFSZ; ulimit -f <n>; <bun> <script>'`. T9 uses `n=4`
  and 64 KiB of `randomBytes`. T10 uses `n=0`, and its child calls only `writeBranchRef` on a repository the parent
  built. The child's stdout is a pipe, because the limit also applies to a file.
- T11: `HEAD` and `config` have constant content, so seed them with other bytes before opening the descriptor.
- T12 to T16: `FakeTransport` never hangs. Pass a transport that rejects on abort, and seed rows through the store,
  because dispatch admits only 4.
- T17 restarts through `startTestRunner`, not through `recoverOnStartup` with a stub.
- T19 needs `timeoutMs: RUNNER_MAX_TIMEOUT_MS`; the default envelope allows 22 to 38 retries.
- Every runner `*.test.ts` file imports `./no-network.ts` on line 1.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled eleven questions on 2026-12-25 (see `decision-challenges.md`). Main points: receipt stickiness
is scoped by `erasedAtIso <= lastAt`; one conditional put, retried by the step; send cap of 8; backoff ceiling counted
from stage completion; verifier-only separator check; no duration-table change.

Legal was considered: the receipt is Article 17 evidence. No legal position changes, because the receipt keeps its
fields and its meaning gets stricter. Product is not relevant: no UI file is in the lists. No other domain is affected.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "DI-4: writing the purge receipt can overwrite an earlier `runner-acknowledged` result" | Item map DI-4 | mapped |
| 2 | "DI-5: git object and ref writes are not atomic" | Item map DI-5 | mapped |
| 3 | "PERF-1: no global in-flight callback delivery cap" | Item map PERF-1 | mapped |
| 4 | "a restart resets the backoff, so every pending row retries fast for 15 min" | Item map PERF-1r backoff | mapped |
| 5 | "a fault that alternates between two reasons logs every retry" | Item map PERF-1r logs | mapped |
| 6 | "S-01: canonical-hmac does not reject separators in method/path/domain" | Item map S-01 | mapped |
| 7 | "has no mutation self-test proving it fails on a forbidden import" | Guard 1 | mapped |
| 8 | "share the vectors only, no web-platform import of `contract/`" | Guard 2 | mapped |
| 9 | "the Node-run test drivers sit outside the runner tsconfig `include`" | Guard 3 | mapped |
| 10 | "duration-table rows for the new suites (missing rows fall back to MEMBER_TIMEOUT)" | GH-5 section | mapped (rows already exist since #14442; verified, reason recorded) |
| 11 | "anchor it at line start" | Guard 4 | mapped |
| 12 | "Rebuild the committed Worker bundles" | Phase 6 | mapped |
| 13 | "Each item needs a test that goes red on revert" | Test Scenarios column 3, Phase 7, Guard Contract | mapped |
| 14 | "Do NOT edit runner-apply.sh in this PR" | Holds paragraph, AC 11 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| DI-4 to CV4-1 code and test files | asks 1 to 11 | asked |
| `worker/dist/*.js` | ask 12 | asked |
| `worker-runner.integration.test.ts`, `cf-runtime-runner-credentials.test.ts` | — | inferred — justification: their stubs of the changed ports break or drop the new option |
| Etag support in ports, adapter and fake | — | inferred — justification: without a conditional put, an acknowledgement that lands between read and write is still lost |
| `extra.storedResult` on the event | — | inferred — justification: after DI-4 the event and the receipt can differ, and the alert owner must tell the two cases apart |
| Anchors for `PRIVACY_HMAC_DOMAIN` and `direction:` | — | inferred — justification: same defect in the same test block as ask 11 |
| ADR-352 addendum and runbook sentence | — | inferred — justification: three ADR statements and one runbook sentence would be false after this PR |

### Split Assessment

- Subsystems touched: 4 — `apps/factory-orchestrator`, `apps/factory-runner`, `apps/web-platform`, `knowledge-base`
- Planned files: 25 | Estimated changed lines: 900 (bundles excluded)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — runner items (DI-5, PERF-1, PERF-1r, A1, TS-2) apart from Worker and contract items. Not
  taken: the ruling of 2026-12-22 on #14500 fixed this set as PR 2 with one merge gate. S-01 and the vectors are read
  by both sides, and web-platform changes one test file. Commits follow the phases, so review can go part by part.

## Acceptance Criteria

- [ ] 1. T1 to T20 pass, and each has been seen red under the mutant named for it; the list is in the PR body
- [ ] 2. After an acknowledged purge, no later unacknowledged write of the same erasure cycle changes the receipt; one of a new cycle does (T1 to T3)
- [ ] 3. `putIfUnchanged` is the only write path for `*.runner-receipt.json`
- [ ] 4. `engine/git-objects.ts` has one `writeFileSync` call, in the helper, and no `EEXIST` branch
- [ ] 5. No more than `CALLBACK_MAX_IN_FLIGHT` sends run at once, and a purge never waits for a slot (T12 to T16)
- [ ] 6. The verifier never throws on a bad method, path or domain (T20)
- [ ] 7. The fixture has 18 vectors, exactly one with the privacy domain; both count floors and the driver's literal say 18
- [ ] 8. No file under `apps/web-platform/server` or `apps/web-platform/lib` imports from `apps/factory-orchestrator/`
- [ ] 9. Every row of the four Guard Contract matrices exists as a test or is recorded in the mutant battery
- [ ] 10. `build-worker.ts --check` passes on the pushed head with Bun 1.4.4 (CI's parity test)
- [ ] 11. `git diff --name-only origin/main...HEAD` lists no `.tf` file, `runner-apply.sh`, `runner-scripts.test.sh` or `suite-durations*.tsv`
- [ ] 12. ADR-352 has the 2026-12-25 addendum with its three points; the runbook sentence is corrected, and its `jq` prints `storedResult`
- [ ] 13. Runner, Worker and web-platform `tsc` pass, and the Node 24 leg passes. The Worker config excludes tests, so
  a stale bucket stub shows only in the test run
- [ ] 14. The PR body says "Ref #14460" and "Ref #14501", and contains no closing keyword for either
- [ ] 15. #14460 has the GH-5 reason; #14501 has one line saying the full duration regeneration must merge before the
  next PR that edits `runner-scripts.test.sh`

## Risks & Mitigations

- **Live R2 semantics are unproven.** If R2 always refused the condition, the write would throw and emit
  `purge_workflow_threw`, which is loud. If it ignored the condition, today's behaviour returns. The first staging drill
  of #14327 shows it.
- **The retry relies on a platform default.** `adaptCfWorkflowStep` passes no retry config. A comment at the throw names
  the default. If a config with fewer retries is ever added, the read-decide-put needs its own loop.
- **Clock difference.** `erasedAtIso` and `lastAt` come from Worker clocks in different invocations. A skew that made
  `lastAt` earlier than `erasedAtIso` would only drop stickiness, which is the safe side.
- **Send cap under a hanging Worker.** A send holds a slot for up to 30 s. With 8 slots, delay starts at about 24
  pending rows (CTO estimate, not measured).
- **A caller bug in method, path or domain** shows as a remote `invalid_signature`, not as a local error. No current
  caller can cause it: paths come from `URL.pathname` or `assertSegmentId` output, and methods and domains are constants.
- **Bundle drift.** Local Bun is 1.5.0 and the pin is 1.4.4. `--check` passes with 1.5.0 today. CI is the authority.
- **What the merge starts.** `web-platform-release.yml` runs on any push to `main` under `apps/web-platform/**`, so this
  PR starts a release although only a test changed there. The rebuilt `dist/` stays a pending in-place Worker update
  until the next authorized staging apply.

**Precedent check.**

| Pattern | Precedent | This plan |
|---|---|---|
| Atomic file write | `apps/web-platform/server/git-config-atomic.ts`: temp beside the target, `renameSync`, unlink on error, no fsync | Same steps. The temp is at the gitDir root, because a file beside a ref would be read as a ref |
| Conditional R2 write | `apps/cla-evidence/scripts/r2-conditional-put.sh`: `If-None-Match: *` over the S3 API | Same condition through the Workers binding, plus `etagMatches` for a replace |
| Concurrency slots | none found in `apps/` TypeScript | No precedent; the pattern is novel here, so T12 to T16 carry it |

## Out of Scope

AS-19, TDE-2 and SHIP-1 to SHIP-3 (next PR that edits `runner-apply.sh`); DI-2, DI-3 and S-05 (first real-engine run);
the Article 30 comment (own PR); and the items the ruling closed (DI-6, S-02, TS-3, CS-03/04/05/09/10, GH-4, PERF-5,
SA-A3, SA-B4). All are already tracked on #14460 or #14501.

## References

- #14460, #14501, #14500 (ruling of 2026-12-22), #14503 (holds), #14327 (cutover), PR #14707
- `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
