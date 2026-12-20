# Tasks: feat-one-shot-14326-factory-runner-build

Plan: `knowledge-base/project/plans/2026-12-20-feat-factory-runner-build-adr-352-plan.md` (ADR-352 Obligation
matrix, issue #14326). Rulings: `decision-challenges.md` in this directory. One PR, six review commits (1, 2, 3,
4a, 4b, 5), squash-merged. Operator holds stand (see the plan's `## Operator Holds`); no task below applies
Terraform.

## Phase 0: Baseline

- [ ] 0.1 Record baseline pass counts in the PR body: `bun test apps/factory-orchestrator/worker/`,
  `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check`,
  `bash apps/factory-orchestrator/infra/main.test.sh`.
- [ ] 0.2 Record `apps/web-platform/node_modules/.bin/tsc -p apps/factory-orchestrator/worker/tsconfig.json`; fix
  or file pre-existing errors.
- [ ] 0.3 Write `apps/factory-runner/test/node-runtime.test.sh` case 1 (RED first): WAL open with pragma read-back,
  contract import via type stripping, one golden vector, `node:sqlite` stderr check, inside
  `mirror.gcr.io/library/node:24-trixie-slim@<digest>` with the unit's repo-root mount.
- [ ] 0.4 Cite the Cloudflare Workflows per-instance step limit in the PR body (becomes `WORKFLOW_STEP_BUDGET`).
- [ ] 0.5 Measure vendor TLS 1.3 support (Doppler, Better Stack uptime and ingest, `mirror.gcr.io`) and the pinned
  cloudflared `/ready` behaviour (F18); confirm the Doppler download API name filter; record in the PR body.
- [ ] 0.6 Confirm the Worker `tsc` step's `ci.yml` job is not skipped by the `test-webplat` oracle on a factory-only
  diff; fix the container `--memory` figure above the 2 GiB tmpfs.

## Phase 1: Shared contract (commit 1)

- [ ] 1.1 `git mv` the golden-vector fixture to `apps/factory-orchestrator/contract/fixtures/`.
- [ ] 1.2 Create `contract/bytes.ts` (helpers moved out of `worker/src/contracts.ts`, which re-imports them).
- [ ] 1.3 Create `contract/canonical-hmac.ts` (five directions incl. `runner-to-worker-response`, nonce-free
  signature verifier, response verifier, `tenantIdHash` delegating byte for byte to `sha256HexString` with a
  tombstone-key parity test); `compounding-pipeline.ts` uses `tenantIdHash`.
- [ ] 1.4 Create `contract/runner-wire.ts` (closed `as const` sets, `ADMISSION_CAP`, `LOG_KEYS`,
  `WORKFLOW_STEP_BUDGET`, `LOG_EVENTS`, the F21 identifier validator, the F22 origin allowlist, envelope key set, `parseRunnerResponse`/`parseDispatchRequest`/`parseReconcileReply`).
- [ ] 1.5 Repoint every Worker importer; `worker/tsconfig.json` `include: ["src", "../contract"]`.
- [ ] 1.6 Add synthesized vectors: `credentialGrade: true` for all five directions, signed 202/409 responses, purge
  request and purge 200.
- [ ] 1.7 `worker/test/contract-imports.test.ts` import-shape test (relative `./*.ts` only, no `node:`, nothing under `../worker`); TSDoc on all
  exports.
- [ ] 1.8 Verify: worker suite green with only import changes, `build-worker.ts --check` green, Worker `tsc` clean.

## Phase 2: Worker obligations (commit 2)

- [ ] 2.1 Failing tests first: `runner-response-signing.test.ts`, `dispatch-runner-mapping.test.ts`,
  `runner-purge-workflow.test.ts`, `callback-attempt-reason.test.ts`, bridge tests per reconcile branch.
- [ ] 2.2 `WorkflowStepPort` gains `sleep` (`cf-adapters.ts` and the three test fakes); step callbacks never throw.
  `dispatchWithRetries(stepPrefix)` used by both dispatch sites; shared attempt budget; 15 s floor; 502 to
  reconcile, 530 terminal; exhaustive `never` switches.
- [ ] 2.3 Signed-response verification on dispatch/reconcile/purge and the sink's signed 202.
- [ ] 2.4 Reconcile binding per F2 (`earlier_attempt_active`, `stale_epoch_rejected`), 503 retry loop (F3),
  reconcile after `waitForEvent` timeout (F4), `tenantIdHash` in reconcile and callbacks (F1), `projectIdHash` in
  callbacks and the F21 identifier refusal at `hetzner_tunnel` ingress.
- [ ] 2.5 Callback rules: `stageAttempt` required, closed `reason` enum, `outcome` enum, dedup key, mapping of
  `reason=timeout` to `timed_out`.
- [ ] 2.6 `RunnerPurgeWorkflow` with hash-only params and `isTenantErasedByHash` (F19), created right after
  `installTenantTombstone` whenever a purge config resolves (F6), ordered `-r1`..`-r5` probe, receipt under
  `v1/erased-tenants/`, telemetry including the final catch; `cf-entrypoint.ts` export.
- [ ] 2.7 23 h cap in `hetzner_tunnel` mode, 120 s `timeoutMs` floor, explicit `opKey` required, `/health`
  `dispatchMode`.
- [ ] 2.8 `live-staging-smoke.ts --target runner`; new `live-runner-dr-drill.ts`.
- [ ] 2.9 List union consumers found by the three `cq-union-widening-grep-three-patterns` greps in the PR body;
  rebuild both bundles.

## Phase 3: Runner service (commit 3)

- [ ] 3.1 `apps/factory-runner/package.json`, `tsconfig.json` (borrowed toolchain, F13), `README.md`.
- [ ] 3.2 Failing tests first for every FR-1, FR-4, FR-5, FR-7, FR-9, FR-11, FR-12, FR-14, FR-24, FR-25 case,
  using `BlockingStageEngine` and the `no-network.ts` preload.
- [ ] 3.3 `store.ts` (STRICT schema with CHECK constraints, `project_id_hash`, unique partial indexes,
  `user_version` bootstrap, `secure_delete`, `temp_store=MEMORY`, checkpoint after purge and sweep, decode guard,
  pragma read-back, synchronous non-nesting transaction helper, no upserts on `ops`), `state-mount.ts`, `config.ts`
  (file-read secrets, origin and listen-host allowlists).
- [ ] 3.4 `server.ts`, `request-auth.ts`, request pipeline, `dispatch.ts`, `reconcile.ts`, `purge.ts`,
  `admission.ts` with the request invariants (nonce on every verified request, `request_refused` lines, no signing
  of a request that failed verification, F21 validator, four-step purge order, reconcile hash binding).
- [ ] 3.5 `stage-runner.ts`, `engine/*` (pure-JS git object writer), `callbacks.ts` (`postCallback`, D5 table,
  unlisted-answer retry), `startup-recovery.ts` (before `listen()`), `sweeper.ts` (readdir-then-running-set order, stuck-row sweep); one
  `completeIfRunning()` terminal-write helper.
- [ ] 3.6 `log.ts` (typed allowlist, injected `strict`), `main.ts` (rejection handlers, ordered shutdown).
- [ ] 3.7 Node 24 leg: remaining `node-runtime.test.sh` cases and `node --test test/store.node-check.ts`.
- [ ] 3.8 Every runner `*.test.ts` imports `./no-network.ts` on line 1. CI wiring: `run_suite` entries for the bun suite, `host.test.sh`, `runner-scripts.test.sh`,
  `node-runtime.test.sh`; `AFFECTED_APPS_FACTORY_RUNNER_PATHS`; heavy-lane registration; Worker `tsc` in `ci.yml`.

## Phase 4a: Host files (commit 4a)

- [ ] 4a.1 `bootstrap.sh` (`--no-block` starts, `systemd-cat -t factory-runner-boot`, main-ancestry check, F20),
  `luks-open.sh` (T9 rule, by-id device, `_luks_created_now` mkfs gate, own key over a pipe), `secrets-fetch.sh`
  (two phases, per-consumer 0600 files, atomic writes, token via curl config on a pipe, three-secret latch),
  `heartbeat.sh` (60 s beat, `/health` and cloudflared `/ready`, `runner_heartbeat` line).
- [ ] 4a.2 Units: luks, secrets-base, secrets, runner (dedicated bridge network, `-p 127.0.0.1:8787:8787`,
  bind-mounted secrets file, journald log driver, container flags), cloudflared (pinned `.deb`, non-root,
  `--metrics`, `TimeoutStartSec=60`), Vector and heartbeat (non-root, `SyslogIdentifier=`), nftables table unit
  `Before=docker.service`; journald drop-in; `docker-daemon.json`; `vector.toml` (journald only, listed scrub
  patterns).
- [ ] 4a.3 cloud-init hardening: pinned `.deb` packages, `env -i` with non-secret names only, no secret on argv,
  dedicated `table inet factory_runner` (never `flush ruleset`), per-boot shred list plus fixed-string sweep, no
  swap, `ssh_pwauth: false`, `disable_root: true`, `lock_passwd`, masked sshd, time-sync ordering, `WORKER_ORIGIN`
  templated (F22).
- [ ] 4a.4 `host.test.sh` asserting all of the above.

## Phase 4b: Terraform and scripts (commit 4b)

- [ ] 4b.1 `main.tf` (hcloud `~> 1.63.0`, `coalesce` placeholder token, `cloudflare.dns` alias), lock file.
- [ ] 4b.2 `runner-variables.tf`, `runner-guards.tf`, `runner-access.tf`, `runner-doppler.tf`, `runner-volume.tf`,
  `runner-host.tf`, `runner-tunnel.tf` (v5 shapes), `runner-tunnel-up.tf`, `runner-cloud-init.yml`, `worker.tf` purge
  Workflow.
- [ ] 4b.3 `runner.auto.tfvars` (eight inputs, digest included, F24) with `.gitignore` negation; `runner-expected-sets.json`.
- [ ] 4b.4 Scripts, all in a closed environment: `runner-apply.sh` (preflight probes incl. DNS collision, contract
  skew, heartbeat existence and `TF_LOG*` refusal; `steady` stage, F24; tmpfs plan and `plan.json`; quiesce;
  mint-apply flow with trap revoke, token check and boot-marker poll; token count),
  `runner-plan-shape.sh` (import and unparseable-plan refusal), `mint-runner-read-token.sh` (fd handoff),
  `create-betterstack-source.sh` (heartbeat find-only, no alert, `--pause`),
  `runner-access-jwt-probe.sh`, `runner-observability-probe.sh`, `runner-decommission-offtf.sh`.
- [ ] 4b.5 Tests: `runner-stages.tftest.hcl`, F8 real-provider fixture plans, `tests/runner-closed-sets.sh` sourced
  by `main.test.sh` with Guard 1 and Guard 3 mutation rows, shared `TF_PLUGIN_CACHE_DIR`, `runner-scripts.test.sh`
  with synthesized stubs, both cloud-init render arms, the `cloudflare.dns` null-token plans, Guard 1 row 9 and
  Guard 4 row 6.
- [ ] 4b.6 `infra-validation.yml` Dockerfile trigger and `infra-validation-detect.test.sh` case.
- [ ] 4b.7 Rehearse both rollback arms in a scratch detached worktree; write the recipe into runbook §3.

## Phase 5: Records (commit 5)

- [ ] 5.1 ADR-352 amendments (status `accepted`, F1-F24 and T-ruling deltas including corrected T17(b) and T2,
  borrowed toolchain, AP-001 departure, hr-tf-variable exception); ADR-344 §2.3.1 pointer.
- [ ] 5.2 C4 edits and regenerated `model.likec4.json`.
- [ ] 5.3 Runbooks: cutover §2.2 item 2, §3 (stages, transition PRs, resume points, heartbeat arming, rollback),
  §7.3 decommission, Diagnosis steps 2 and 4, pre-A1 heartbeat-PR precondition, post-A1 alerts-PR step with
  the alert queries, `steady` rule, drain precondition; token rotation (runner token, DNS-edit token second
  consumer); Better Stack query.
- [ ] 5.4 Encryption posture ledger rows; expense rows; Article 30 PA-42 brackets and compliance-posture note (CLO
  wording); `apps/factory-orchestrator/README.md`.
- [ ] 5.5 Status-flip sweep of `knowledge-base/legal/`, runbooks and C4 for future-tense or negative runner claims.
- [ ] 5.6 `BASELINE_DECLARED_PROBES` 122 to 123. No `heartbeat-manifest.ts` row in this PR (F23).

## Phase 6: Verification and hand-off

- [ ] 6.1 Run each Quality Gate named in the plan individually (worker and runner bun suites, `build-worker.ts
  --check`, Worker `tsc`, `main.test.sh`, `host.test.sh`, `runner-scripts.test.sh`, `node-runtime.test.sh`,
  census, `lint-guard-contract.py`, `lint-encryption-posture.py`, C4 tests, discoverability test).
- [ ] 6.2 `soleur:gdpr-gate` on the diff; markdownlint on changed `.md` files.
- [ ] 6.3 PR body first line: merging alone changes no production infrastructure (evidence in the plan's Quality
  Gates).
- [ ] 6.4 File one `action-required` issue carrying both operator holds verbatim; `gh issue edit 14327
  --add-blocked-by <N>`; confirm via the `blocked_by` API read.
- [ ] 6.5 File tracking issues for the heartbeat PR (F23, before A1) and the alerts PR (F15, F16, after A1).
