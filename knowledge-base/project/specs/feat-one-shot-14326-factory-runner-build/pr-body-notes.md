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
