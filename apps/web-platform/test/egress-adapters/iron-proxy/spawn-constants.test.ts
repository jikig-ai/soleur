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

import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";
import { EGRESS_HOOK_BUNDLE, EGRESS_INJECTOR_PATH, HOOK_ENV_KEYS, HOOK_MAX_OLD_SPACE_MB, HOOK_MAX_SEMI_SPACE_MB } from "@/server/egress-chain";
import { CHOOM_BIN, PRLIMIT_BIN } from "@/server/prlimit-bin";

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

  it("the injector's environment is PATH and the two Go memory settings (no proxy variable in any case); the hook's own is PATH only", () => {
    const m = /const INJECTOR_ENV: Readonly<Record<string, string>> = Object\.freeze\(\{([^}]*)\}\);/.exec(MAIN);
    expect(m).not.toBeNull();
    const entries = [...`,${m?.[1] ?? ""}`.matchAll(/,\s*(\w+)\s*:\s*"([^"]*)"/g)].map((k) => [k[1], k[2]]);
    expect(Object.fromEntries(entries)).toEqual({ PATH: "/usr/local/bin:/usr/bin:/bin", GOMEMLIMIT: "128MiB", GOGC: "50" });
    expect(`,${m?.[1] ?? ""}`.match(/,\s*[^\s,]/g)).toHaveLength(entries.length);
    expect([...HOOK_ENV_KEYS]).toEqual(["PATH"]);
    expect(MAIN).toMatch(/env: \{ \.\.\.INJECTOR_ENV \} as NodeJS\.ProcessEnv,/);
  });

  it("the dispatcher spawns the bundle the build script writes (HOOK_OUTFILE)", async () => {
    const build = (await import(join(APP, "scripts", "build-egress-bundles.mjs"))) as { HOOK_OUTFILE: string };
    expect(EGRESS_HOOK_BUNDLE).toBe(build.HOOK_OUTFILE);
    expect(CHAIN).toMatch(/join\([^)]*process\.cwd\(\), EGRESS_HOOK_BUNDLE\)/);
  });

  it("the measurement's stub-hook injector runs with the same two Go settings as production (#14436)", () => {
    const probe = readFileSync(join(APP, "test", "infra", "egress-chain", "premise-probe.mjs"), "utf8");
    const go = (text: string) => ["GOMEMLIMIT", "GOGC"].map((k) => new RegExp(`\\b${k}: "([^"]+)"`).exec(text)?.[1]);
    expect(go(probe)).toEqual(go(MAIN));
    // They come last in the object, so no row's `extraEnv` wins over them.
    expect(probe).toMatch(/\.\.\.\(overrides\.extraEnv \?\? \{\}\), GOMEMLIMIT: "[^"]+", GOGC: "[^"]+" \}/);
    expect(go(MAIN)).not.toContain(undefined);
  });

  it("the container script starts the hook with production's limits, and both scripts render production's body cap (#14436)", () => {
    const script = (f: string) => readFileSync(join(APP, "test", "infra", "egress-chain", f), "utf8");
    const container = script("memory-peak-container.mjs");
    expect(container).toContain(`"--max-old-space-size=${HOOK_MAX_OLD_SPACE_MB}", "--max-semi-space-size=${HOOK_MAX_SEMI_SPACE_MB}", EGRESS_HOOK_PATH`);
    expect(container).toContain('spawn(CHOOM_BIN, ["-n", "1000", "--", PRLIMIT_BIN, "--core=0", "--", ...node], {');
    expect(VEND_BODY_CAP_BYTES % (1024 * 1024)).toBe(0);
    for (const text of [container, script("premise-probe.mjs")]) expect(text).toMatch(new RegExp(`^const VEND_BODY_CAP_BYTES = ${VEND_BODY_CAP_BYTES / 1024 / 1024} \\* 1024 \\* 1024;$`, "m"));
  });

  it("the hook is spawned through the shared CHOOM_BIN (#14436) and PRLIMIT_BIN with --core=0 before node (CTO R2), and each path is spelled once", () => {
    expect(PRLIMIT_BIN).toBe("/usr/bin/prlimit");
    expect(CHAIN).toMatch(/import \{ CHOOM_BIN, PRLIMIT_BIN \} from "\.\/prlimit-bin";/);
    expect(CHAIN).toMatch(/io\.spawn\(CHOOM_BIN, \["-n", "1000", "--", PRLIMIT_BIN, "--core=0", "--", io\.nodePath\(\), `--max-old-space-size=\$\{HOOK_MAX_OLD_SPACE_MB\}`, `--max-semi-space-size=\$\{HOOK_MAX_SEMI_SPACE_MB\}`, rt\.hookPath, HOOK_CHAIN_DIR_FLAG, rt\.dir\]/);
    // The one place that starts a hook: a second one could leave the launchers out.
    expect(CHAIN.match(/\bio\s*\.\s*spawn\b/g)).toHaveLength(1);
    expect(CHAIN.match(/\bnodeSpawn\b/g)).toHaveLength(2); // the import, and the default of `io.spawn`
    expect(CHAIN).not.toMatch(/\bspawn\b[^;]*\}\s*=\s*(?:\w+\.)*io\b/);
    expect(CHOOM_BIN).toBe("/usr/bin/choom");
    expect(CHAIN).not.toMatch(/\/usr\/bin\/(?:prlimit|choom)/);
    const c4 = stripComments(readFileSync(join(APP, "server", "c4-render.ts"), "utf8"), "c4-render.ts");
    expect(c4).not.toContain('"/usr/bin/prlimit"');
  });
});
