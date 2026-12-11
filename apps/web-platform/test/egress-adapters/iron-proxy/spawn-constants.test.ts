/**
 * #11637 PR-3b2 Phase 5 (CTO Q6, R21; Guard 5 row 4b): the hook entry point and the dispatcher's chain module agree on the
 * injector's one constant spawn path (the chain finds the injector in the hook's group by it, and the reaper and the group
 * kill match it), and the injector's environment is an allowlist that holds no proxy variable.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { EGRESS_INJECTOR_PATH, HOOK_ENV_KEYS } from "@/server/egress-chain";

const MAIN = readFileSync(join(__dirname, "..", "..", "..", "server", "egress-adapters", "iron-proxy", "main.ts"), "utf8");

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
});
