import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

import { DOGFOOD_ACCOUNT_IDS } from "@/server/github/customer-bindings";
import committedGateARecords from "@/server/github/gate-a-binding-records.json";

const REPO_ROOT = resolve(__dirname, "../../..");
const GUARD_SCRIPT = resolve(REPO_ROOT, "scripts/customer-dpa-register-guard.sh");
const BOOTSTRAP_SCRIPT = resolve(
  REPO_ROOT,
  "scripts/bootstrap-customer-github-app.sh",
);
const TS_BINDINGS_PATH = resolve(
  REPO_ROOT,
  "apps/web-platform/server/github/customer-bindings.ts",
);
const REGISTER_PATH = resolve(
  REPO_ROOT,
  "knowledge-base/legal/customer-dpa-register.md",
);
const BINDINGS_PATH = resolve(
  REPO_ROOT,
  "apps/web-platform/server/github/gate-a-binding-records.json",
);

const RECORD_ID_CORE = "(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}";

describe("Customer DPA register parity (ADR-350, #14422)", () => {
  it("verifies gate-a-binding-records.json parity against customer-dpa-register.md via the single guard script", () => {
    const stdout = execFileSync(
      "bash",
      [
        GUARD_SCRIPT,
        "--register",
        REGISTER_PATH,
        "--bindings",
        BINDINGS_PATH,
        "assert-parity",
      ],
      { encoding: "utf8" },
    );
    expect(stdout.trim()).toMatch(
      /^customer-dpa-register-parity:ok records=\d+ admissible=\d+$/,
    );

    const registerText = readFileSync(REGISTER_PATH, "utf8");
    expect(registerText).toMatch(/^executed_rows:\s*\d+\s*$/m);
    const hasZeroRowsFrontmatter = /^executed_rows:\s*0\s*$/m.test(registerText);
    if (hasZeroRowsFrontmatter) {
      expect(committedGateARecords).toEqual([]);
      expect(stdout.trim()).toBe(
        "customer-dpa-register-parity:ok records=0 admissible=0",
      );
    }
  });

  it("pins shared Gate-A schema constants and regex anchors across TS, guard Python, and bootstrap Python", () => {
    const tsSource = readFileSync(TS_BINDINGS_PATH, "utf8");
    const guardSource = readFileSync(GUARD_SCRIPT, "utf8");
    const bootstrapSource = readFileSync(BOOTSTRAP_SCRIPT, "utf8");

    // 1. DOGFOOD_ACCOUNT_IDS parity between customer-bindings.ts and bootstrap-customer-github-app.sh
    const bootstrapDogfoodMatch = bootstrapSource.match(
      /^DOGFOOD_ACCOUNT_IDS\s*=\s*\{([^}]+)\}/m,
    );
    expect(bootstrapDogfoodMatch).not.toBeNull();
    const bootstrapDogfoodIds = bootstrapDogfoodMatch![1]
      .split(",")
      .map((s) => Number(s.trim()));
    expect(bootstrapDogfoodIds).toEqual([...DOGFOOD_ACCOUNT_IDS]);

    // 2. MAX_BINDINGS_ENV_CHARS / MAX_CHARS parity
    const tsMaxMatch = tsSource.match(/const MAX_BINDINGS_ENV_CHARS = ([0-9_]+);/);
    const bootstrapMaxMatch = bootstrapSource.match(/^MAX_CHARS = (\d+)$/m);
    expect(tsMaxMatch).not.toBeNull();
    expect(bootstrapMaxMatch).not.toBeNull();
    expect(Number(tsMaxMatch![1].replaceAll("_", ""))).toBe(
      Number(bootstrapMaxMatch![1]),
    );

    // 3. FORBIDDEN_JSON_KEYS / FORBIDDEN_KEYS set equality across all 3 files (anchored declarations)
    const parseQuotedSet = (raw: string): string[] =>
      [...raw.matchAll(/"([^"]+)"/g)].map((m) => m[1]).sort();
    const tsForbidden = tsSource.match(
      /^const FORBIDDEN_JSON_KEYS = new Set\(\[([^\]]+)\]\);$/m,
    );
    const guardForbidden = guardSource.match(/^FORBIDDEN_KEYS = \{([^}]+)\}$/m);
    const bootstrapForbidden = bootstrapSource.match(
      /^FORBIDDEN_KEYS = \{([^}]+)\}$/m,
    );
    expect(tsForbidden).not.toBeNull();
    expect(guardForbidden).not.toBeNull();
    expect(bootstrapForbidden).not.toBeNull();
    const expectedForbidden = ["__proto__", "constructor", "prototype"];
    expect(parseQuotedSet(tsForbidden![1])).toEqual(expectedForbidden);
    expect(parseQuotedSet(guardForbidden![1])).toEqual(expectedForbidden);
    expect(parseQuotedSet(bootstrapForbidden![1])).toEqual(expectedForbidden);

    // 4. RECORD_ID_RE core pattern parity and strict Python \A...\Z anchoring (never trailing-\n matching $)
    const tsRegexLine = tsSource.match(/^const RECORD_ID_RE = \/\^(.+)\$\/;$/m);
    const guardRegexLine = guardSource.match(
      /^RECORD_ID_RE = re\.compile\(r"\\A(.+)\\Z"\)$/m,
    );
    const bootstrapRegexLine = bootstrapSource.match(
      /^RECORD_ID_RE = re\.compile\(r"\\A(.+)\\Z"\)$/m,
    );
    expect(tsRegexLine?.[1]).toBe(RECORD_ID_CORE);
    expect(guardRegexLine?.[1]).toBe(RECORD_ID_CORE);
    expect(bootstrapRegexLine?.[1]).toBe(RECORD_ID_CORE);

    // 5. MAX_SAFE_INT parity in bootstrap-customer-github-app.sh (no stale 9007199054740991 typo)
    expect(bootstrapSource).not.toContain("9007199054740991");
    expect(bootstrapSource).toMatch(
      new RegExp(`^MAX_SAFE_INT = ${Number.MAX_SAFE_INTEGER}$`, "m"),
    );
  });
});
