#!/usr/bin/env node
// OpenCode sibling broker & native plugin esbuild bundles (CTO T43 / TS M4).
//
// Emits three self-contained ESM bundles:
//   - infra/opencode-broker-supervisor.mjs
//   - infra/opencode-broker-sidecar.mjs
//   - infra/opencode-broker-plugin.mjs (+ infra/opencode-broker-plugin.sha256)
//
// Side-effect free on import: test/opencode-broker-bundles.test.ts builds from
// the exact exported frozen option objects with `{ metafile: true, write: false }`
// to enforce closure allowlists and deterministic SHA-256 pinning.

import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const APP_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

export const BROKER_SUPERVISOR_BUNDLE_OPTIONS = Object.freeze({
  absWorkingDir: APP_ROOT,
  entryPoints: ["server/opencode-broker-supervisor.ts"],
  outfile: "infra/opencode-broker-supervisor.mjs",
  bundle: true,
  platform: "node",
  target: "node24",
  format: "esm",
  packages: "bundle",
  legalComments: "none",
  logLevel: "warning",
});

export const BROKER_SIDECAR_BUNDLE_OPTIONS = Object.freeze({
  absWorkingDir: APP_ROOT,
  entryPoints: ["server/opencode-broker-sidecar.ts"],
  outfile: "infra/opencode-broker-sidecar.mjs",
  bundle: true,
  platform: "node",
  target: "node24",
  format: "esm",
  packages: "bundle",
  legalComments: "none",
  logLevel: "warning",
});

export const BROKER_PLUGIN_BUNDLE_OPTIONS = Object.freeze({
  absWorkingDir: APP_ROOT,
  entryPoints: ["server/opencode-broker-plugin.ts"],
  outfile: "infra/opencode-broker-plugin.mjs",
  bundle: true,
  platform: "node",
  target: "node24",
  format: "esm",
  packages: "bundle",
  legalComments: "none",
  logLevel: "warning",
});

export async function buildOpencodeBrokerBundles(overrides = {}) {
  const esbuild = await import("esbuild");
  const supervisor = await esbuild.build({
    ...BROKER_SUPERVISOR_BUNDLE_OPTIONS,
    ...overrides,
  });
  const sidecar = await esbuild.build({
    ...BROKER_SIDECAR_BUNDLE_OPTIONS,
    ...overrides,
  });
  const plugin = await esbuild.build({
    ...BROKER_PLUGIN_BUNDLE_OPTIONS,
    ...overrides,
  });

  if (overrides.write !== false) {
    const pluginPath = path.join(APP_ROOT, BROKER_PLUGIN_BUNDLE_OPTIONS.outfile);
    const sha = createHash("sha256")
      .update(readFileSync(pluginPath))
      .digest("hex");
    writeFileSync(
      path.join(APP_ROOT, "infra/opencode-broker-plugin.sha256"),
      `${sha}  /usr/local/share/soleur/opencode-broker-plugin.mjs\n`,
      "utf8",
    );
  }

  return { supervisor, sidecar, plugin };
}

if (
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  await buildOpencodeBrokerBundles();
}
