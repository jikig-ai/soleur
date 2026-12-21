# PR body notes — feat-one-shot-14326-factory-runner-build

Working notes for the PR body (issue #14326, ADR-352). Each section is appended by the work phase that measured it.

## Baseline

Measured 2026-12-20 on branch HEAD `5ee3447292` before any commit-1 change, bun 1.5.0, TypeScript 5.9.3.

| Gate | Command | Exit | Result |
|---|---|---|---|
| Worker bun suite | `bun test apps/factory-orchestrator/worker/` | 0 | 317 pass, 0 fail, 4723 `expect()` calls, 14 files |
| Bundle parity | `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` | 0 | `dist/index.js` and `dist/dispatch-sink.js` match their entries |
| Infra guard | `bash apps/factory-orchestrator/infra/main.test.sh` | 0 | 94 passed, 0 failed |
| Worker type-check | `apps/web-platform/node_modules/.bin/tsc -p apps/factory-orchestrator/worker/tsconfig.json` | 0 | clean, zero diagnostics (`include: ["src"]`, so tests are not type-checked) |

Notes:

- The first `main.test.sh` run failed `terraform validate` and `terraform test` because the Terraform registry timed
  out while downloading cloudflare 5.30.0 (`Client.Timeout exceeded while awaiting headers`). A second run with
  `TF_PLUGIN_CACHE_DIR=$HOME/.terraform.d/plugin-cache` (the provider was already cached) passed 94/94. This was a
  transient network failure, not a pre-existing defect.
- No pre-existing Worker `tsc` errors, so nothing was filed under `wg-when-an-audit-identifies-pre-existing`.

## Workflows step limit

Source: Cloudflare Workflows limits page, <https://developers.cloudflare.com/workflows/reference/limits/>
(page `dateModified` 2026-12-15, read 2026-12-20).

- Row, verbatim: "Maximum steps per Workflow | 1,024 | 10,000 (default) / configurable up to 25,000" (Workers Free |
  Workers Paid).
- Footnote, verbatim: "`step.sleep` does not count towards the maximum steps limit".
- Instance ID limit, verbatim: "Maximum length of a Workflow instance ID | 100 characters | 100 characters".

`WORKFLOW_STEP_BUDGET` in `apps/factory-orchestrator/contract/runner-wire.ts` is set to **1,024**, the smallest
documented figure (Workers Free). It holds whichever plan the account is on, so the retry budget never depends on a
plan setting no repo file records. The shared retry budget of 120 `step.do` attempts per `dispatchWithRetries` call
(each attempt pairs with a `step.sleep`, which does not count) stays far below it, even when a run hits both dispatch
sites and the reconcile loops.

## ci.yml tsc job placement

Finding (read-only, `.github/workflows/ci.yml` not edited): the Worker `tsc` step belongs in job `test-webplat`, right
after the step "Type-check web-platform", with the same `if: strategy.job-index == 0` gate. That is the job that
already runs `npm ci --ignore-scripts` in `apps/web-platform`, so `./node_modules/.bin/tsc` exists there. Suggested
step:

```yaml
      - name: Type-check factory-orchestrator worker
        if: strategy.job-index == 0
        run: ./node_modules/.bin/tsc -p ../factory-orchestrator/worker/tsconfig.json
        working-directory: apps/web-platform
```

Why a factory-only diff still runs it:

- `ci.yml` has no `paths:` filter on `pull_request`, `merge_group` or `push`, and `test-webplat` has no
  path-conditioned `if:`.
- The oracle lane (`oracle-selection`, `scripts/ci-oracle-lane.sh`) can put `test-webplat` in `skip_legs` only when
  `oracle_only=true`, meaning every changed path is inside the oracle surface. No `apps/factory-orchestrator/` or
  `apps/factory-runner/` path is in `scripts/ci-oracle-surface.txt` (grep for `factory` finds nothing), so a factory
  diff is never oracle-only and never skips the leg.
- The type-check is a plain step, not a `scripts/test-all.sh` suite, so the `AFFECTED_*_PATHS` selection in
  `scripts/lib/test-affected-paths.sh` cannot skip it.

Remaining skip paths, both safe:

- `draft-light` skips `test-webplat` on a draft PR push only when `CI_DRAFT_LIGHT` is `on`. The `test` aggregator then
  fails with "full battery owed at ready", so a ready PR always runs it.
- `push-dedupe` elides it on a `push` to main whose merge_group run already passed.

`test-bun` was considered and rejected. It is in the light set (it also runs on drafts), but it installs only the
root and kb-semantic dependencies, not web-platform's, so `tsc` is not present there.

## Commit 1 (shared contract) verification

| Gate | Exit | Result |
|---|---|---|
| `bun test apps/factory-orchestrator/worker/` | 0 | 405 pass, 0 fail, 5140 `expect()` calls, 17 files (baseline 317 / 14; +3 files: `runner-wire.test.ts`, `contract-imports.test.ts`, `canonical-hmac-contract.test.ts`; the golden suite gains 9 vectors x 3 cases + 1 case) |
| `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` | 0 | both bundles match; Bun bundles `../contract/*.ts` with `root` unchanged (no widening needed) |
| `tsc -p apps/factory-orchestrator/worker/tsconfig.json` | 0 | clean; `include` is now `["src", "../contract"]` |
| `bash apps/factory-orchestrator/infra/main.test.sh` | 0 | 101 passed (includes concurrent Phase 4b additions) |

- Bundle size: `dist/index.js` 190,875 -> 191,409 bytes, `dist/dispatch-sink.js` 34,005 -> 34,245 bytes. The
  unused contract exports (wire tables, parsers, log sets, origin allowlist) are tree-shaken out of both bundles, so
  Worker behaviour is unchanged.
- Existing tests changed only their import paths, except two edits the plan names: `canonical-hmac-golden.test.ts`
  (moved fixture path, 5 directions, the credential-grade rule, the D5 response-vector case) and
  `runner-tunnel-bridge.test.ts` (`srcFiles()` also scans `contract/`).
- Fixture: 8 existing vectors unchanged apart from an explicit `"credentialGrade": false`; 9 new synthesized
  vectors (`expectedHex` from `openssl dgst -sha256 -hmac`, body digest from `sha256sum`): one 48-byte
  credential-grade vector per direction, signed 202 and 409 responses, the purge request and the signed purge 200.
- Node type-stripping smoke (local Node v26.15.1, not the pinned 24): importing `contract/canonical-hmac.ts` and
  `contract/runner-wire.ts` directly reproduced 17/17 vectors.

## Phase 0.5 measurements

Measured 2026-12-20 from a workstation (curl 8.23.0, OpenSSL 4.1.1), read-only GETs of `/`:

| Endpoint | `curl --tlsv1.3 --tls-max 1.3 -sS -o /dev/null -w '%{http_code}'` | Negotiated |
|---|---|---|
| `api.doppler.com` | 302 | TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 |
| `uptime.betterstack.com` | 302 | TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 |
| `s2457081.eu-fsn-3.betterstackdata.com` (ingest family `s<id>.eu-fsn-3.betterstackdata.com`, from `apps/web-platform/infra/vector.toml`) | 200 | TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 |
| `mirror.gcr.io` | 302 | TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 |

All four complete a TLS 1.3-only handshake, so `secrets-fetch.sh`'s `--tlsv1.3` and `heartbeat.sh`'s ping cannot fail
on protocol version. All four also negotiated the hybrid group X25519MLKEM768 from this client; the runner host's own
curl (Ubuntu 24.04, OpenSSL 3.0) will not offer ML-KEM, so the host rows stay `classical-exception` until the
post-A3 probe.

- cloudflared `/ready` behaviour (F18): **not measured**. No cloudflared binary is available locally, and the
  measurement rule for this run forbids installing system packages. `heartbeat.sh` requires HTTP 200 from
  `http://127.0.0.1:20241/ready` (the unit's fixed `--metrics 127.0.0.1:20241`), which is the documented contract;
  the non-200-before-connection behaviour stays to be recorded at the first attended boot.
- Doppler download API name filter: confirmed at https://docs.doppler.com/reference/secrets-download. The query
  parameter is `secrets`: "Comma-delimited list of secrets to include in the download. Defaults to all secrets if
  left unspecified." `project` and `config`: "Not required if using a Service Token." `format=json` returns a flat
  `{NAME: value}` object. `secrets-fetch.sh` requests exactly its phase's names through `secrets=`.
- Node 24 base (`mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001…2143`, web-platform's pinned digest,
  Node v24.23.0): `await import("node:sqlite")` prints no `ExperimentalWarning`, so `factory-runner.service` runs
  plain `node apps/factory-runner/src/main.ts` (no `--disable-warning` flag).
- `apps/factory-runner/host/vector.toml` validated with the pinned Vector 0.43.1 (`vector validate`), and the
  scrub program run through `vector vrl` against the five pattern fixtures: every credential redacted, `_CMDLINE`
  dropped by the field allowlist, an ordinary marker line unchanged.

## Phase 2 union consumers

Widened unions and types in Phase 2, and every consumer found. Greps run over `apps/factory-orchestrator/worker/src`
and `worker/scripts` (tests compare kinds directly and are not listed).

**`cq-union-widening-grep-three-patterns`** (`DispatchOutcome` gains `attempt_in_flight`, `tenant_not_admitted`,
`stage_timeout_exceeds_runner_cap`, `runner_busy`, `runner_busy_exhausted`, `store_unavailable`,
`response_signature_invalid`, `ingress_refused`, and `reconcile_by_op_key` status 502; `ExternalReconcileResult`
gains `earlier_attempt_active`, `stale_epoch_rejected`, `runner_claimed_tenant_erased`, `store_unavailable`, and an
optional `reason` on `found_completed`):

- (a) `const _exhaustive: never` rails: `workflow.ts` `classifySignedDispatchAnswer` (runner code),
  `terminalForCallbackReason` (`CALLBACK_REASONS`), `continuationFor` and `dispatchWithRetries` (`DispatchOutcome`),
  the reconcile switch in `run()` (`ExternalReconcileResult`), the two continuation switches in `run()`;
  `runner-tunnel-bridge.ts` reconcile reply kind and attempt order. Unchanged rails (other unions): `cf-adapters.ts`
  scope, `compounding-pipeline.ts` kind, `index.ts` privacy action (x3), `runner-tunnel-bridge.ts` mode.
- (b) `.kind === "` if-ladders: `workflow.ts` (`retryable_upstream` status guard and `store_unavailable` code read in
  `dispatchWithRetries`; the `store_unavailable` loop in `reconcileWithRetries`; `unexpected_status` extra in
  `commitDispatchFailure`; `reconcile_by_op_key` reason in the reconcile-required event; `probe_error` reason in the
  reconcile failure arm; `found_completed` in the F4 after-wait branch). Each reads one named kind and falls through
  to an exhaustive rail or a typed default, so none silently drops a new kind. New ladders on new types:
  `index.ts` (`runnerPurge.kind`), `runner-purge-workflow.ts` (`outcome.kind === "acknowledged"`),
  `runner-tunnel-bridge.ts` (`value.kind === "found_running"` after the exhaustive attempt switch),
  `live-runner-dr-drill.ts` (`purge.kind`). `live-staging-smoke.ts` keeps `outcome.kind !== "accepted"` (fail-closed
  for every new kind).
- (c) `?.kind === "`: no hits.

**`hr-type-widening-cross-consumer-grep`** (shared types crossing the event/JSON boundary):

- `WorkflowStepPort` gains `sleep`: `cf-adapters.ts` `adaptCfWorkflowStep` (+ `cloudflare-workers.d.ts`
  `WorkflowStep.sleep`), test fakes `helpers.ts` `FakeWorkflowRuntime.createStepForInstance` (memoized, advances the
  fake clock), `cf-runtime-runner-credentials.test.ts` `recordingStep`, `privacy-endpoints.test.ts` (two inline
  steps), `supabase-run-repo.test.ts` (one inline step), `workflow-tunnel.test.ts` (two replay steps).
- `MinimalOrchestratorEnvelope` gains optional `reason`; `OrchestratorProvider.deliverEvent` payload becomes
  `StageCallbackPayload` (raw or `HashedCallbackEnvelope`): `index.ts` callback handler (mode-selected validator,
  hash or raw ownership compare, run-not-found tombstone by hash), `CloudflareOrchestratorAdapter.deliverEvent`
  (`assertStageCallbackPayload`), `FactoryRunWorkflow.assertCallbackOwnership` (mode-selected), the
  `FactoryRunResult.callbackEnvelope` field (no other reader). `dispatch-sink.ts` and `compounding-pipeline.ts`
  keep `assertMinimalOrchestratorPayload`, which now refuses `tenantIdHash`/`projectIdHash` in a raw envelope
  (they were unknown keys before, so no accepted input changes).
- `ENVELOPE_KEYS` (contract) gains `reason`, `tenantIdHash`, `projectIdHash`: `contracts.ts`
  `ALLOWED_ENVELOPE_KEYS` and the contract's `parseDispatchRequest`, both validating the new keys.
- `PrivacyEraseResponse.phase` gains `runner_purge_schedule`: `index.ts` `incompleteEraseResponse`; the only external
  reader, `apps/web-platform/server/factory-orchestrator-privacy.ts`, keys its retry on `status === 503` and
  `reason === "art17_purge_incomplete"`, never on `phase`, so it retries the new phase like the others.
- `GuardRefusalReason` gains `timeout_ms_exceeds_hetzner_tunnel_cap`, `op_key_required`,
  `identifier_embeds_tenant`: thrown only by `dispatchStageOverTunnel` and `CloudflareOrchestratorAdapter.startRun`
  in `hetzner_tunnel` mode; `main-guard-do.ts` and `merge-service.ts` use the type for their own reasons and never
  receive these.
- `FactoryWorkerEnv` gains `dispatchMode` and `runnerPurge`; `CfRuntimeEnv` gains `FACTORY_RUNNER_PURGE_URL` and
  `RUNNER_PURGE_WORKFLOW`: built only in `cf-runtime.ts` `toWorkerEnv`; the S2 source scan pins the declaration
  set and the `resolveRunnerPurgeConfig(` / `createRunnerPurgeClient(` call sites.

## Rollback rehearsal

The PR lands as one squash commit, `<squash>`. Both arms were rehearsed offline on 2026-12-20 in scratch copies of
the tree: `git archive` read-only extracts, with no git write and no Terraform state. The runbook §3 edit belongs to
Phase 5.

**Arm 1: before A1** (only Apply 0 has run, so state holds `terraform_data.runner_guard[0]` and
`cloudflare_workflow.runner_purge`):

1. Run `git revert <squash>` in a PR, then merge it.
2. Apply with the bare pre-#14326 form, because the revert also deletes `runner-apply.sh` and the Guard 1 table:
   `factory_tf plan -input=false -out=<tmpfs dir>/revert.tfplan`, then read the change list with
   `factory_tf show -json <plan> | jq -r '.resource_changes[] | select(.change.actions != ["no-op"]) | "\(.change.actions | join(",")) \(.address)"'`.
   Run `factory_tf apply <plan>` only when that list is exactly the expected plan below; this manual check stands in
   for Guard 1 on this one apply (runbook §3.1, "Rollback of PR #14442").

Expected plan: delete `terraform_data.runner_guard[0]`, delete `cloudflare_workflow.runner_purge`, and update both
`cloudflare_workers_script` bundles.

How it was rehearsed: `terraform graph` was run on `origin/main`'s root (the revert state, 32 nodes) and on the
branch root (59 nodes). The 27 nodes found only on the branch are exactly the runner resources and data sources.
Below `runner_stage = access`, every one of those runner resources has count 0. So the only branch addresses in state
after Apply 0 are the guard and the purge workflow. No `prevent_destroy` resource exists in state yet, so the revert
plan cannot stop on one.

**Arm 2: after A1.** A full revert would drop the `prevent_destroy` resources (the Doppler project, the `stg`
environment, the LUKS key and the volume) from the configuration, and the apply would stop on them. Instead, in one PR:

1. Restore `apps/factory-orchestrator/worker/` from `<squash>^` on top of HEAD. Keep `apps/factory-orchestrator/contract/`.
2. In `infra/worker.tf`, also remove the `RUNNER_PURGE_WORKFLOW` binding and `resource "cloudflare_workflow"
   "runner_purge"`.
   - The rehearsal showed this is required. The restored Worker does not export `RunnerPurgeWorkflowEntrypoint`:
     a grep of the restored `worker/` found zero hits.
   - A binding to a missing class would make the script upload fail. That is the expected Cloudflare behaviour; it
     was not measured live.
   - With both removed, `terraform validate` and `fmt -check` pass.
3. Update the pins that `main.test.sh --guard-only` then fails on in the rehearsal. It reported exactly 4 FAIL lines:
   - the closed-set violation "expected exactly 1 RUNNER_PURGE_WORKFLOW binding". In the same section, also drop
     `cloudflare_workflow.runner_purge` from the workflow closed set and lower the `seen_workflows` floor to 1.
   - the anchors of mutation rows M90, M91 and M92. Delete those three rows.
   - The rehearsal did not cover two more updates. Drop `cloudflare_workflow.runner_purge` from the `none` set in
     `runner-expected-sets.json`. Drop the node from `RCS_GUARD3_EXPECTED_NODES` in `tests/runner-closed-sets.sh`.
     Both checks are skipped under `--guard-only`.
4. Rebuild both bundles. Run the worker suite and `build-worker.ts --check`. Adjust
   `apps/factory-runner/test/worker-runner.integration.test.ts`, which imports the Worker.
5. Apply through `runner-apply.sh steady`.
   - Expected plan: delete `cloudflare_workflow.runner_purge` and update both bundles. These addresses are outside
     `runner_owned`, so `steady` admits them.
   - The host, tunnel, Access and Doppler resources stay unchanged. With the old Worker, nothing dispatches to the
     host. To retire the host after that, lower `runner_stage` one step per reviewed PR (the rollback sets in
     `runner-expected-sets.json`).

## Status-flip sweep

Phase 5 task 5.5, run 2026-12-20. Scope: `knowledge-base/legal/`, `knowledge-base/engineering/operations/runbooks/`,
`knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4`. Terms searched: `factory-runner`,
`factory runner`, `stage runner`, `Gate 3`, `ADR-352`, on lines that also say `will`, `PLANNED`, `not built`,
`proposed` or `does not exist`. Each hit is listed below with its anchor and what was done.

Legal registers (CLO append-only wording, "on the merge of PR #14442", void if unmerged):

1. `article-30-register.md` PA-42, `**Scope note (read first).**` ("STATUS: NOT LIVE — Gate 1 synthetic feasibility
   spike only"). A dated bracket was appended: the runner is built but not provisioned, admits synthetic
   `tenant-staging-*` only, and the status remains NOT LIVE for personal data.
2. PA-42 `(d) Recipients` ("Hetzner Online GmbH (processor — EU stage-runner execution host `hel1`)"). A dated bracket
   adds the dedicated Hetzner project, the EU location set `hel1`/`fsn1`/`nbg1`, the dedicated Better Stack source
   `soleur-factory-runner-stg` and the runner's own Tunnel and Access app. A separate dated Superseded marker corrects
   the entity `Better Stack s.r.o.` in that cell only.
3. PA-42 `(e)` ("Hetzner `hel1` compute remains intra-EU"). No edit: still true for the whole set, since `fsn1` and
   `nbg1` are in Germany. The (d) bracket records the widened set.
4. PA-42 `(f) Envisaged retention periods` and `(g) Technical & organisational measures (Art. 32)`. These carry no
   negative claim. Dated brackets were added per the CLO ruling (runner retention bounds; measures 10 to 17).
5. PA-42 `(h) Lawful basis & data-subject rights` ("Prospective Gate 3+ (pre-Gate-3 counsel gate)"). No edit: it is
   about Gate 3 authorization, not the build.
6. `compliance-posture.md`, the `Hetzner Online GmbH` DPA row. One dated Notes-column sentence was added.
7. `data-processing-agreement-template.md` item `4. **Access control.**` ("NOT LIVE for Customer Data pending Gate 3
   authorization"). No edit: still true.
8. `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`, `**Runner limb (design only, ADR-352 `proposed`; not built).**`.
   **Not edited:** this is a dated counsel brief, a historical record of what was sent for review. The PA-42 brackets
   carry the current state. Residual for the CLO if counsel is re-briefed.
9. `drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` ("ahead of Gate 3"). No edit: still true.

Runbooks:

10. `adr-344-factory-runner-tunnel-cutover.md`. The following hits were edited:
    - the `> **STOP. Do not execute this runbook yet.** The Factory runner is not built` banner, which is kept under a
      dated Superseded marker below a new status banner;
    - "What this does" ("dedicated Hetzner runner (PLANNED, #14326)"), rewritten;
    - `## 1. Topology (PLANNED, built by #14326)`, retitled;
    - the §1 **Wire contract.** bullet ("v0 (proposed) ... ADR-352, proposed ... unsigned in v0"), which got a dated
      Superseded bracket;
    - the variable-gated staging paragraph ("they do not exist today"), rewritten with a dated marker;
    - §2.2 item 1 ("ADR-352 moved from `proposed` to accepted"), which got a dated gate on PR #14442;
    - §2.3 ("Each item below is false as of 2026-12-17"), which got a dated note on the five #14326 rows;
    - §7.3 step 5 ("the separate decommission step #14326 writes"), replaced by the written decommission.
11. No other runbook under `runbooks/` matched.

C4:

12. `model.c4` `factoryRunner` and its edges (PLANNED / not built) were rewritten in task 5.2 to "built, not
    provisioned - Gate 3 target". After the edit the sweep finds no runner hit in `model.c4` or `views.c4`. The
    remaining matches are unrelated: the `#14182` credential proxy and a GitHub Actions runner edge.

Outside the sweep scope but fixed in the same pass: `apps/factory-orchestrator/README.md` ("stage runner is not built",
"Runner wire contract v0 (proposed)", and the golden-vector path moved to `contract/fixtures/`).
