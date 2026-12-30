/**
 * #11637 PR-3b2 Phase 5 (CTO Q6, R21; Guard 5 row 4b): the hook entry point and the dispatcher's chain module agree on the
 * injector's one constant spawn path (the chain finds the injector in the hook's group by it, and the reaper and the group
 * kill match it), and the injector's environment is an allowlist that holds no proxy variable. Every anchor reads the source
 * with comments stripped, so a commented-out old line cannot satisfy it (pattern P3-5, cq-assert-anchor-not-bare-token).
 *
 * Review fixes: the hook bundle the dispatcher spawns is the one the build script writes (pattern P3-4), and the hook is
 * spawned through the shared `PRLIMIT_BIN` with `--core=0` (CTO R2), with no second spelling of the prlimit path.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { EGRESS_HOOK_BUNDLE, EGRESS_INJECTOR_PATH, HOOK_ENV_KEYS } from "@/server/egress-chain";
import { PRLIMIT_BIN } from "@/server/prlimit-bin";

import { stripComments } from "../../approval/source-scan";

const APP = join(__dirname, "..", "..", "..");
const MAIN = stripComments(readFileSync(join(APP, "server", "egress-adapters", "iron-proxy", "main.ts"), "utf8"), "main.ts");
const CHAIN = stripComments(readFileSync(join(APP, "server", "egress-chain.ts"), "utf8"), "egress-chain.ts");

describe("the hook's spawn constants", () => {
  it("main.ts spawns exactly the chain module's injector path, and spells it once", () => {
    expect(MAIN).toContain(`const EGRESS_INJECTOR_PATH = "${EGRESS_INJECTOR_PATH}";`);
    expect(MAIN.split(`"${EGRESS_INJECTOR_PATH}"`)).toHaveLength(2);
    expect(MAIN).toMatch(/spawn\(EGRESS_INJECTOR_PATH, \["-config", join\(dir, CHAIN_FILES\.injectorConfig\)\]/);
  });

  it("the injector's environment is PATH only (no proxy variable in any case), like the hook's own", () => {
    const m = /const INJECTOR_ENV: Readonly<Record<string, string>> = Object\.freeze\(\{([^}]*)\}\);/.exec(MAIN);
    expect(m).not.toBeNull();
    const keys = [...`,${m?.[1] ?? ""}`.matchAll(/,\s*(\w+)\s*:/g)].map((k) => k[1]);
    expect(keys).toEqual(["PATH"]);
    expect([...HOOK_ENV_KEYS]).toEqual(["PATH"]);
    expect(MAIN).toMatch(/env: \{ \.\.\.INJECTOR_ENV \} as NodeJS\.ProcessEnv,/);
  });

  it("the dispatcher spawns the bundle the build script writes (HOOK_OUTFILE)", async () => {
    const build = (await import(join(APP, "scripts", "build-egress-bundles.mjs"))) as { HOOK_OUTFILE: string };
    expect(EGRESS_HOOK_BUNDLE).toBe(build.HOOK_OUTFILE);
    expect(CHAIN).toMatch(/join\([^)]*process\.cwd\(\), EGRESS_HOOK_BUNDLE\)/);
  });

  it("the hook is spawned through the shared PRLIMIT_BIN with --core=0 before node (CTO R2), and the path is spelled once", () => {
    expect(PRLIMIT_BIN).toBe("/usr/bin/prlimit");
    expect(CHAIN).toMatch(/import \{ PRLIMIT_BIN \} from "\.\/prlimit-bin";/);
    expect(CHAIN).toMatch(/io\.spawn\(PRLIMIT_BIN, \["--core=0", "--", io\.nodePath\(\), `--max-old-space-size=\$\{HOOK_MAX_OLD_SPACE_MB\}`, `--max-semi-space-size=\$\{HOOK_MAX_SEMI_SPACE_MB\}`, rt\.hookPath, HOOK_CHAIN_DIR_FLAG, rt\.dir\]/);
    expect(CHAIN).not.toContain("/usr/bin/prlimit");
    const c4 = stripComments(readFileSync(join(APP, "server", "c4-render.ts"), "utf8"), "c4-render.ts");
    expect(c4).not.toContain('"/usr/bin/prlimit"');
  });
});
