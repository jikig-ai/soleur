#!/usr/bin/env node
// The egress chain's hook bundle (#11637 PR-3b2; plan Phase 3; Guard 10, AC-L13b).
//
// One bundle: server/egress-adapters/iron-proxy/main.ts -> infra/egress-hook.mjs, a self-contained ESM file the runner image
// runs with plain `node` (no node_modules, no TypeScript, no devDependency at run time: @grpc/grpc-js, proto-loader and
// protobufjs are inlined). The Dockerfile builder stage runs THIS script (`node scripts/build-egress-bundles.mjs`), and
// test/egress-adapters/iron-proxy/hook-closure.test.ts builds from the SAME exported options object with
// `{ metafile: true, write: false }` and walks `metafile.inputs`: what the test scans is what the image runs. A second,
// inline esbuild call for the hook anywhere is a Guard 10 failure (the Dockerfile-pins-the-script row).
//
// Side-effect free on import: the build runs only when this file is the main module. `absWorkingDir` is the app root, so
// metafile input keys are app-relative paths (`server/...`, `node_modules/...`) the same way in the test and in the image.
// The output is a build artifact (.gitignore); the forwarder's .mjs stays committed source.

import path from "node:path";
import { fileURLToPath } from "node:url";

const APP_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

/** The hook entry point. Guard 10's harness row: the test must build exactly this entry. */
export const HOOK_ENTRY = "server/egress-adapters/iron-proxy/main.ts";
/** The bundle the dispatcher spawns (server/egress-chain.ts resolves it under process.cwd(), /app in the image). */
export const HOOK_OUTFILE = "infra/egress-hook.mjs";

/** The virtual module main.ts imports for the proto text, and the vendored file it resolves to. */
export const TRANSFORM_PROTO_MODULE = "egress-hook:transform-proto";
export const TRANSFORM_PROTO_FILE = "server/egress-adapters/iron-proxy/transform.proto";

/** Resolves TRANSFORM_PROTO_MODULE to the vendored file (loaded as text by the `.proto` loader below); nothing else. */
const transformProtoPlugin = Object.freeze({
  name: "egress-hook-transform-proto",
  setup(build) {
    build.onResolve({ filter: /^egress-hook:transform-proto$/ }, () => ({ path: path.join(APP_ROOT, TRANSFORM_PROTO_FILE) }));
  },
});

/** The esbuild options for the hook bundle: the ONE object both the image build and the closure scan use. */
export const HOOK_BUNDLE_OPTIONS = Object.freeze({
  absWorkingDir: APP_ROOT,
  entryPoints: [HOOK_ENTRY],
  outfile: HOOK_OUTFILE,
  bundle: true,
  platform: "node",
  target: "node24",
  format: "esm",
  // grpc-js is CommonJS and `require`s node built-ins (http2, ...): give the ESM bundle a real `require`.
  banner: { js: 'import { createRequire as __soleurCreateRequire } from "node:module"; const require = __soleurCreateRequire(import.meta.url);' },
  // The vendored transform.proto is embedded as text through TRANSFORM_PROTO_MODULE (main.ts parses it with protobufjs;
  // proto-loader has no string API).
  loader: { ".proto": "text" },
  plugins: [transformProtoPlugin],
  // Every package is inlined: the runner stage has no devDependency.
  packages: "bundle",
  legalComments: "none",
  logLevel: "warning",
});

export async function buildEgressBundles(overrides = {}) {
  const esbuild = await import("esbuild");
  return esbuild.build({ ...HOOK_BUNDLE_OPTIONS, ...overrides });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  await buildEgressBundles();
}
