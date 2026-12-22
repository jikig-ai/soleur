---
title: Widening OpenCode production routes fans out to five sandbox deny-census mirrors
date: 2026-12-22
category: engineering
tags: [opencode, sandbox-canary, bwrap, deny-census, openrouter, review]
---

# Widening OpenCode production routes fans out to five sandbox deny-census mirrors

## Problem

Adding a new provider route (`opencode-openrouter-byok`, `credentialEnvVar: "OPENROUTER_API_KEY"`) to `apps/web-platform/server/opencode-route-config.ts` widened `deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES)` and therefore widened `buildAgentSandboxConfig().credentials.envVars`. Independent review caught two downstream CI-blocking parity surfaces that do not derive automatically from the TypeScript builder:

1. `apps/web-platform/infra/lib/sdk-bash-probe.mjs` (`smokeSandboxConfig().credentials.envVars`, enforced by `test/sdk-bash-probe-parity.test.ts`).
2. `apps/web-platform/infra/sandbox-canary-argv.json` (real-SDK canonical `bwrapSetupArgv`, enforced by CI's `sandbox-canary-capture-gate` `--verify` byte-diff and `test/sandbox-vendored-argv-tail.test.ts`).

Additionally, driving an in-process HTTP stand-in (`test/helpers/anthropic-stub.ts`) alongside `spawnSync` deadlocks the event loop so the stub never answers HTTP requests; the child capture invocation must use async `Bun.spawn` / `child_process.spawn`.

## Solution

Whenever a new `credentialEnvVar` lands in `OPENCODE_PRODUCTION_ROUTES`, update and verify all five lockstep surfaces before committing:

1. `apps/web-platform/server/agent-auth-env-vars.ts` — add dedicated hosted-OpenCode-only exclusions (`LEGACY_EXCLUDED_SERVICE_PROVIDERS` / `LEGACY_EXCLUDED_SERVICE_ENV_VARS`) when the credential must stay out of legacy Claude injection while remaining in the sandbox deny census.
2. `apps/web-platform/test/web-egress.test.ts` — update the `ENTITLED_DENY_LITERAL` snapshot.
3. `apps/web-platform/infra/lib/sdk-bash-probe.mjs` — append `{ name: "<ENV_VAR>", mode: "deny" }` to `smokeSandboxConfig().credentials.envVars` and run `test/sdk-bash-probe-parity.test.ts`.
4. `apps/web-platform/infra/sandbox-canary-argv.json` — refresh via real-SDK `--capture` + `--verify` inside the pinned `node:24-trixie-slim` deploy base image (never hand-author). Locally this runs at `$0.00` external spend and zero live credentials by hosting `test/helpers/anthropic-stub.ts` inside the container and invoking `sandbox-canary.mjs --capture` and `--verify` asynchronously via `Bun.spawn` with `ANTHROPIC_BASE_URL` pointed at the local stub.
5. Verify with `test/sandbox-canary.test.ts`, `test/sandbox-vendored-argv-tail.test.ts`, `test/sandbox-credential-deny-argv.test.ts`, and `test/sdk-bash-probe-parity.test.ts`.

## Prevention

- Include `test/sdk-bash-probe-parity.test.ts`, `test/sandbox-canary.test.ts`, `test/sandbox-vendored-argv-tail.test.ts`, and `test/server/session-llm-egress-census.test.ts` in the mandatory local test run for any PR touching `server/opencode-*.ts`, `server/agent-auth-env-vars.ts`, or `server/agent-runner-sandbox-config.ts`.
- Never use `spawnSync` in the same Node/Bun process that hosts an in-process `http.createServer` test stub.
- `test/server/session-llm-egress-census.test.ts` counts TypeScript `import type` declarations toward `ENGINE_DEPENDENCY_IMPORTERS`; pure leaf modules (e.g. `server/opencode-model-config.ts`) must declare structural interfaces instead of importing types from `server/opencode-launcher.ts`.
- Avoid single-occurrence `.replace("{", ...)` in test fixtures (triggers CodeQL `js/incomplete-sanitization`); construct mutated JSON strings via `startsWith("{")` + `slice(1)`.
