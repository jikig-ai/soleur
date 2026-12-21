import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

import committedGateARecords from "@/server/github/gate-a-binding-records.json";

const REPO_ROOT = resolve(__dirname, "../../..");
const GUARD_SCRIPT = resolve(REPO_ROOT, "scripts/customer-dpa-register-guard.sh");
const REGISTER_PATH = resolve(
  REPO_ROOT,
  "knowledge-base/legal/customer-dpa-register.md",
);
const BINDINGS_PATH = resolve(
  REPO_ROOT,
  "apps/web-platform/server/github/gate-a-binding-records.json",
);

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
    const hasZeroRowsFrontmatter = /^executed_rows:\s*0\s*$/m.test(registerText);
    if (hasZeroRowsFrontmatter) {
      expect(committedGateARecords).toEqual([]);
      expect(stdout.trim()).toBe(
        "customer-dpa-register-parity:ok records=0 admissible=0",
      );
    }
  });
});
