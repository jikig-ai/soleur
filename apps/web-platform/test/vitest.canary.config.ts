// Deploy-time canary vitest config (#2640). ci-deploy.sh runs
//   docker exec -w /app soleur-web-platform-canary /usr/bin/env -i \
//     PATH=… HOME=/tmp CI=true SOLEUR_ISOLATION_TEST_HOST=1 \
//     SOLEUR_ISOLATION_TIERS=direct SOLEUR_ISOLATION_IN_IMAGE=1 \
//     /usr/local/bin/vitest run --config test/vitest.canary.config.ts
// inside the canary container (root = cwd = /app) before the prod swap —
// env -i scrubs the canary's Config.Env (the prod env-file) out of the suite.
// The exact argv is pinned by ci-deploy-container-run.test.sh CWI-1.
//
// NO specifier-resolution forms in this file — that is load-bearing, not
// style (#9860). In the image vitest is a global `npm install -g` and /app
// has no `node_modules/vitest`, so a bare specifier here (e.g.
// `import { defineConfig } from "vitest/config"`, an `export … from`
// re-export, `import(…)`, `require(…)`) resolves against nothing and the
// whole probe fails at config-load with `[UNRESOLVED_IMPORT]`. Type-only
// clauses (`import type`, `import { type X }`) are permitted — TypeScript
// erases them, so they resolve nothing at runtime; the pin uses the AST
// extractor, which knows the difference. `import.meta` alone is likewise
// allowed, but `import.meta.resolve`/`import.meta.glob` are banned. Suite
// files are different:
// `import { describe } from "vitest"` inside test/*.test.ts resolves
// internally to the running install. Pinned by the specifier assertions in
// test/dockerfile-vitest-version-pin.test.ts.
//
// Why a standalone config and not the repo vitest.config.ts: that config's
// `globalSetup` (test/global-setup-git-tripwire.ts) and project `setupFiles`
// (test/setup-node.ts) live under test/, which .dockerignore prunes from the
// image — only the three-file probe payload below is re-included. This config
// therefore carries no setup hooks and no project fan-out: just the isolation
// suite, in the node environment.
//
// `cacheDir`: the canary exec runs as USER soleur and /app/node_modules is
// root-owned, so vitest's default cache location is unwritable — /tmp is the
// canary's tmpfs mount.
//
// This file is `.ts`, so vitest's `configLoader: bundle` loads it through
// the ESM path: bundle in memory, write `<nearest node_modules>/.vite-temp/
// <name>.timestamp-*.mjs`, then `import()` it (fallback target is this file's
// own dir — root-owned in the image). /app/package.json is type:module, so
// the in-memory CJS path never applies. The Dockerfile bakes
// `node_modules/.vite-temp` owned by uid 1001 for exactly this write — drop
// it and the probe fails at "failed to load config" (v0.335.5 verdict).
export default {
  cacheDir: "/tmp/vitest-cache",
  test: {
    environment: "node",
    include: ["test/sandbox-isolation.test.ts"],
    // The direct tier spawns real bwrap sandboxes on the canary host; give it
    // the headroom the query-tier timeouts encode (FR8/FR9 run up to 300s
    // locally) without letting a deadlocked sandbox hold the deploy's
    // host-side `timeout` cap open. The probe wrapper still bounds total
    // runtime; these bound per-test and per-hook hangs.
    testTimeout: 120_000,
    hookTimeout: 60_000,
  },
};
