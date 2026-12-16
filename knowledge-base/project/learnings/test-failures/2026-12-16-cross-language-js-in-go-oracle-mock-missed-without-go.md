---
title: "Cross-Language JS-in-Go Oracle Mocks Break Silently When Adding Entry-Point Preconditions Locally Without Go"
date: 2026-12-16
category: test-failures
issue: "#13895"
epic: "#13620"
pr: "#14245"
tags:
  - keyward
  - cloudflare-workers
  - go
  - bun
  - cross-language-tests
  - mocks
---

# Cross-Language JS-in-Go Oracle Mocks Break Silently When Adding Entry-Point Preconditions Locally Without Go

## Problem & Root Cause

During Fix Round 1 of `#13895` (`keyward` `reset-label` admin op), we added an entry-point instance-binding check `isLabelInstance(state, env, label)` at the top of `handleLabel()` in `apps/keyward/worker/src/label-do.js` to block direct-DO cross-label replay (`state.id?.equals(doStub(env, label).id) === true`).

All 741 tests in `bun test apps/keyward/worker/` passed because `apps/keyward/worker/test/helpers.js` already provided `state.id` and `env.KEYWARD.jurisdiction("eu").idFromName(...)`. However, `apps/keyward/host/internal/enroll/body_oracle_test.go` embeds an inline JavaScript snippet executed via `bun -e` that calls `handleLabel(state, env, "enroll", req)` directly with a minimal mock:

```js
const state = { storage: { get: async () => undefined, transaction: async () => { throw new Error("no write"); } } };
const env = { KEYWARD: { jurisdiction() { throw new Error("no DO"); } } };
```

Because `go` is not installed on the local workstation, `go test` did not run locally, so the regression was invisible to `bun test`. With `isLabelInstance` added, the embedded oracle threw/returned `400 {"error":"refused","reason":"label"}` instead of `409 no_window`, `413 age_r_too_large`, and `400 body`, which would have failed CI's Go suite. Fix Round 1's `code-quality-analyst` caught it by inspecting `body_oracle_test.go` and executing its embedded `bun -e` script directly.

## Solution

1. Grep for all callers of the modified entry point across the ENTIRE subsystem (`grep -rn "handleLabel(" apps/keyward/`), not just `*.js`/`*.ts` files.
2. Update the inline JS mock in `apps/keyward/host/internal/enroll/body_oracle_test.go` to supply a matching EU `state.id` and `env.KEYWARD.jurisdiction("eu").idFromName` while continuing to throw `Error("no DO")` on any non-`"eu"` jurisdiction or any `.fetch()` call:

```js
const mkId = (name) => ({ name, equals(o) { return o?.name === name; } });
const state = { id: mkId("prd"), storage: { get: async () => undefined, transaction: async () => { throw new Error("no write"); } } };
const env = { KEYWARD: { jurisdiction(j) { if (j !== "eu") throw new Error("no DO"); return { idFromName: mkId }; }, get(id) { return { id, fetch() { throw new Error("no DO"); } }; } } };
```

3. When `go` is absent locally, extract the embedded script literal from `body_oracle_test.go` and run it directly via `bun -e` against `apps/keyward/worker/src/label-do.js` to verify all oracle cases before pushing.

## Prevention

- Whenever strengthening a precondition on a Worker entry point (`handleLabel`, `handleControl`, `decide*`), grep the symbol across all languages under `apps/keyward/` (including `apps/keyward/host/**/*.go`) and execute any embedded `bun -e` oracle scripts directly if `go` is unavailable locally.

## Session Errors

1. **Cross-language Go oracle mock regression (`apps/keyward/host/internal/enroll/body_oracle_test.go`)** — Adding `isLabelInstance(state, env, label)` to `handleLabel` broke `TestEnrollBodyPassesLabelDOValidation` because its embedded JS mock lacked `state.id` and threw in `env.KEYWARD.jurisdiction()`. **Prevention:** Always grep modified entry-point symbols across all subdirectories/languages (`grep -rn "handleLabel(" apps/keyward/`) and execute embedded `bun -e` scripts directly when `go` is not installed locally.
2. **Wrong plugin script paths guessed from memory (`cleanup-merged.sh`, `pipeline-tally.sh`, `prepush-secret-scan.sh`)** — Several shell calls exited 127 (`No such file or directory`) before resolving the actual paths under `plugins/soleur/scripts/` and `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`. **Prevention:** Read the skill's `SKILL.md` or run `find plugins/soleur -maxdepth 4 -name "*.sh"` once rather than guessing script paths from memory.
3. **Degraded `/health` status-code assumption (`label-do.test.js`)** — Initial test expected HTTP `503` on degraded `/health` when Keyward returns HTTP `200 { status: "degraded" }` (with module-level health cache requiring `resetHealthCache(env)`). **Prevention:** Check existing `/health` tests in `control-do.test.js` before asserting status codes on degraded health checks.
4. **`BUN_INSPECT=1` in subprocess CLI test (`admin-cli.test.js`)** — Passing `BUN_INSPECT: "1"` caused Bun's runtime to attempt binding debugger port `1` (`EACCES`) before executing `keyward-admin.ts`. **Prevention:** Test `BUN_INSPECT` in unit-level `refuseInterceptionEnv` / `*Core` tests with injected `env` objects, and use non-runtime-intercepted vars (`HTTPS_PROXY`, `NODE_TLS_REJECT_UNAUTHORIZED`) in real `Bun.spawn` subprocess tests.
5. **Unsupported `--note` flag passed to `run-health-emit.sh`** — Calling `run-health-emit.sh --note ...` printed `unknown arg --note` and skipped phase emission until re-run without `--note`. **Prevention:** Inspect a script's usage header (`head -n 35`) before invoking optional flags.
