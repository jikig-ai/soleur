# factory-runner

The Hetzner-hosted stage executor for the factory orchestrator (ADR-352). The Cloudflare
Worker dispatches stages to it over a Cloudflare Tunnel; the runner signs every answer it
gives, runs the stage, and reports the outcome with a signed HTTPS callback.

- Runtime: Node 24, run straight from source (`node apps/factory-runner/src/main.ts`, type
  stripping, no build step), inside the digest-pinned node:24 image. See
  `host/factory-runner.service`.
- Dependencies: none. Only `node:*` built-ins and the shared wire contract in
  `apps/factory-orchestrator/contract/` (`bytes.ts`, `canonical-hmac.ts`, `runner-wire.ts`).
  A source-scan test enforces this.
- State: one SQLite file (`node:sqlite`, WAL, `synchronous=FULL`, `secure_delete=ON`) on the
  LUKS volume at `/var/lib/factory-runner`. The runner opens it only when the
  `.luks-mapper` sentinel is a regular file. Until then every route answers
  `503 state_store_unavailable` and `/health` fails.
- Identifiers: the runner stores and logs only `tenantIdHash` and `projectIdHash`, never raw
  tenant or project ids.

## Routes

| Route | Purpose |
| --- | --- |
| `POST /v1/dispatch` | Admit one stage attempt. Answers 202, or a refusal from the wire table. |
| `POST /v1/reconcile` | Report the state of the highest attempt for an opKey. |
| `POST /v1/purge` | Erase one tenant: rows, workspaces, in-flight stages and pending callbacks. |
| `GET /health` | `status`, `store` (`check_failed` adds `store_reason`, an errno-coded reason of at most 64 characters), `secrets`, `fresh_store`, `admission`, `workspace_tmpfs_used_pct`. The heartbeat reads it and forwards `store_reason` when present. |

`RUNNER_WIRE_TABLE` in `runner-wire.ts` says which answers are signed. Signed requests use
the 9-field canonical HMAC from `canonical-hmac.ts`.

## Layout

| Path | Role |
| --- | --- |
| `src/main.ts` | Entry point: reads the settings and secrets files, starts the runner, handles signals. |
| `src/server.ts` | HTTP server, request pipeline, health, startup and shutdown. |
| `src/request-auth.ts` | Signature, timestamp and binding-header checks. |
| `src/dispatch.ts`, `src/reconcile.ts`, `src/purge.ts` | Route decisions. Each makes one SQLite transaction. |
| `src/store.ts` | Schema, pragmas, bootstrap and every SQL statement. |
| `src/stage-runner.ts`, `src/engine/*` | Stage execution. The synthetic engine writes a real git commit with pure JS. |
| `src/callbacks.ts` | Signed callback delivery over a TLS 1.3-only agent, with the D5 answer table and retries. |
| `src/sweeper.ts`, `src/startup-recovery.ts` | Retention, stuck-row failure and restart recovery. |
| `src/log.ts` | The only stdout writer. Enforces the D12 field allowlist. |
| `host/` | Host units, bootstrap and scripts (separate suite: `host/host.test.sh`). |

## Settings

Settings come from `/run/config/runner` (or `--config=<path>`), as `KEY=value` lines:
`FACTORY_RUNNER_LISTEN_HOST` (`0.0.0.0` or `127.0.0.1`), `FACTORY_RUNNER_PORT`,
`WORKER_ORIGIN` (the one allowlisted Worker origin), `FACTORY_RUNNER_STATE_DIR`,
`FACTORY_RUNNER_WORKSPACE_ROOT` and `FACTORY_RUNNER_SECRETS_FILE`.

The secrets file holds `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` and `CALLBACK_HMAC_SECRET`. Each
must be at least 32 bytes, and the two must differ.

If the settings or secrets are invalid, the runner logs one `fatal` line and exits 1. A
missing secrets file does not stop the process: `/health` reports `secrets: missing` and
fails.

## Tests

```bash
cd apps/factory-runner
bun test --preload ./test/no-network.ts      # offline suite (also runs from the repo root)
bash test/node-runtime.test.sh               # Node 24 leg in the pinned image (docker)
../web-platform/node_modules/.bin/tsc -p tsconfig.json
```

Every `*.test.ts` imports `./no-network.ts` on line 1. A repo-root `bun test` ignores the
package's `--preload`, and the import keeps that run offline too. A source-scan test checks
for the import.

`node-runtime.test.sh` runs `test/node-runtime.driver.ts` inside the production image. It
uses the production container's confinement plus `--network none`. Without docker it falls
back to a local Node 24. With neither, it prints a loud SKIP, or fails when `CI=true`.
