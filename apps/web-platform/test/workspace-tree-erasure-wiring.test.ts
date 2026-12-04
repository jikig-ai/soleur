// E10 (PR #13387 review): cross-artifact wiring of the workspace-tree erasure reconciler.
//   1. the pause flag: RUNTIME_FLAGS (lib/feature-flags/server.ts) <-> the flag-set-role flip map <-> the
//      reconciler's default `paused` dep all name the same flag and the same FLAG_* env mirror. A drift on any
//      side leaves the emergency stop unflippable (or flipping a flag nobody reads) while every unit test passes.
//   2. server/index.ts starts AND stops the DSAR export temp reaper (its stop sits in the SIGTERM handler).
import { describe, test, expect, vi } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const flagReads: { name: string; identity: unknown }[] = [];
let detailed = { value: true, fellBack: false };
vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readRuntimeFlagDetailed: async (name: string, identity: unknown) => {
    flagReads.push({ name, identity });
    return detailed;
  },
}));

import { ANON_IDENTITY } from "@/lib/feature-flags/server";
import { defaultReconcilerDeps, WORKSPACE_TREE_ERASURE_PAUSE_FLAG } from "../server/workspace-tree-erasure-reconciler";

const APP = join(__dirname, "..");
const REPO = join(APP, "..", "..");
const ENV_MIRROR = "FLAG_WORKSPACE_TREE_ERASURE_RECONCILER_PAUSED";
const stripJs = (t: string) => t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|\s)\/\/.*$/gm, "$1");

describe("pause flag wiring (RUNTIME_FLAGS <-> flip map <-> reconciler)", () => {
  test("RUNTIME_FLAGS maps the reconciler's pause flag to its FLAG_* env mirror", () => {
    const src = stripJs(readFileSync(join(APP, "lib/feature-flags/server.ts"), "utf8"));
    const runtime = src.match(/const RUNTIME_FLAGS = \{([\s\S]*?)\n\} as const;/)?.[1] ?? "";
    expect(runtime).not.toBe("");
    expect(runtime).toContain(`"${WORKSPACE_TREE_ERASURE_PAUSE_FLAG}": "${ENV_MIRROR}",`);
  });

  test("the flag-set-role flip map carries the same name -> env pair (so the operator can flip it)", () => {
    const flip = readFileSync(join(REPO, "plugins/soleur/skills/flag-set-role/scripts/flip.sh"), "utf8");
    const map = flip.match(/declare -A FLAG_ENV_VARS=\(([\s\S]*?)\n\)/)?.[1] ?? "";
    expect(map).not.toBe("");
    expect(map).toContain(`["${WORKSPACE_TREE_ERASURE_PAUSE_FLAG}"]="${ENV_MIRROR}"`);
  });

  test("the reconciler's default paused dep reads exactly that flag, fleet-wide (anonymous identity = the prd role segment)", async () => {
    flagReads.length = 0;
    detailed = { value: true, fellBack: false };
    expect(await defaultReconcilerDeps().paused()).toEqual({ value: true, answered: true });
    expect(flagReads).toEqual([{ name: "workspace-tree-erasure-reconciler-paused", identity: ANON_IDENTITY }]);
    expect(ANON_IDENTITY.role).toBe("prd");
    expect(WORKSPACE_TREE_ERASURE_PAUSE_FLAG).toBe("workspace-tree-erasure-reconciler-paused");
  });

  test("R2-4: an env-mirror fallback (Flagsmith did not answer) is reported as NOT answered", async () => {
    detailed = { value: false, fellBack: true };
    expect(await defaultReconcilerDeps().paused()).toEqual({ value: false, answered: false });
  });
});

describe("server/index.ts wiring of the DSAR export temp reaper", () => {
  test("starts it at boot and stops it in the SIGTERM handler", () => {
    const src = stripJs(readFileSync(join(APP, "server/index.ts"), "utf8"));
    expect(src).toMatch(/import \{[^}]*\bstartDsarExportTempReaper\b[^}]*\bstopDsarExportTempReaper\b[^}]*\} from "\.\/dsar-workspace-source";/);
    const sigterm = src.indexOf('process.on("SIGTERM"');
    expect(sigterm).toBeGreaterThan(-1);
    const start = src.indexOf("startDsarExportTempReaper();");
    expect(start).toBeGreaterThan(-1);
    expect(start).toBeLessThan(sigterm);
    expect(src.slice(sigterm)).toMatch(/stopDsarExportTempReaper\(\);/);
  });
});
