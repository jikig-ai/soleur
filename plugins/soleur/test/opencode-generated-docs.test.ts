import { describe, expect, test } from "bun:test";
import { readFileSync } from "fs";
import { join, resolve } from "path";
import { expectedOpenCodeAdapter } from "../scripts/sync-opencode-adapter";
import { gitCleanEnv } from "./lib/git-clean-env";

const pluginRoot = resolve(import.meta.dir, "..");
const repoRoot = resolve(pluginRoot, "../..");
const instructionsPath = join(pluginRoot, "opencode", "INSTRUCTIONS.md");
const adrRelative = "knowledge-base/engineering/architecture/decisions/ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix.md";
const adrPath = join(repoRoot, adrRelative);

describe("OpenCode generated documents and conditional architecture record", () => {
  test("generated instructions name exact authority, shell/execute behavior, recovery, and panel evidence", () => {
    const text = readFileSync(instructionsPath, "utf-8");
    for (const token of [
      "deny-unclassified",
      "agentClassifications",
      "RS-PREFIX",
      "RS-EXECUTE",
      "deny > ask > allow",
      "coverage=opencode-runtime",
      "authority-unverified",
      "execute.before",
      "restart",
    ]) {
      expect(text, token).toContain(token);
    }
  });

  test("stale two-guard, execute-undecided, and only-spawn-failure clauses are absent", () => {
    const text = readFileSync(instructionsPath, "utf-8");
    expect(text).not.toContain("`browser-snapshot-credential-guard.sh` and `destructive-command-guard.sh` in the order");
    expect(text).not.toContain("Code-mode `execute` calls carry JavaScript rather than a command and are not decided by the Bash guards");
    expect(text).not.toContain("`guard-did-not-run` deny fires only when a guard *script* cannot be spawned");
  });

  test("the committed instructions are byte-identical to a fresh generator walk", () => {
    const expected = expectedOpenCodeAdapter(pluginRoot).get("opencode/INSTRUCTIONS.md");
    expect(expected).toBeDefined();
    expect(readFileSync(instructionsPath, "utf-8")).toBe(expected);
  });

  test("ledger and registration triangle use generated guards and behavior-selected conditional rows", () => {
    const ledger = readFileSync(join(repoRoot, ".claude", "hooks", "opencode-dispositions.tsv"), "utf-8")
      .split("\n")
      .filter((line) => line !== "" && !line.startsWith("#"))
      .map((line) => line.split("\t"));
    const row32 = ledger.find((row) => row[5].includes("review-seat-guard.sh"));
    const row34 = ledger.find((row) => row[3] === "execute");
    const row33 = ledger.find((row) => row[3] === "Bash" && row[5].includes("capture-only"));
    expect(row32?.[1]).toBe('ctx.permission.hook("evaluate")');
    expect(row32?.[4]).toBe("downgraded");
    expect(row34?.[1]).toBe('ctx.tool.hook("execute.before")');
    expect(row34?.[4]).toBe("downgraded");
    expect(row33?.[4]).toBe("bind");
    expect(row33?.[5]).toContain("delivers no decision");
    for (const row of ledger.filter((entry) => entry[4] === "absent-with-reason")) expect(row[1]).toBe("-");
    const runtime = JSON.parse(readFileSync(join(pluginRoot, "opencode", "opencode.json"), "utf-8")) as {
      bashGuards: Array<{ id: string }>;
    };
    for (const guard of runtime.bashGuards) {
      const rows = ledger.filter((row) => row[5].includes(`${guard.id}.sh`));
      expect(rows.length, guard.id).toBe(1);
      expect(rows[0][1], guard.id).not.toBe("-");
      expect(rows[0][6], guard.id).toContain("plugin.ts");
    }
    const plugin = readFileSync(join(pluginRoot, "opencode", "plugin.ts"), "utf-8");
    expect(plugin).not.toContain("BASH_GUARDS");
  });

  test("ADR-339 is additive and preserves every pre-addendum byte and residual", () => {
    const current = readFileSync(adrPath, "utf-8");
    const addendumHeader = "## Addendum — 2026-12-20 (#14415)";
    const addendum = Bun.spawnSync(
      ["git", "log", "--reverse", "--format=%H", "-S", addendumHeader, "--", adrRelative],
      { cwd: repoRoot, env: gitCleanEnv(), stdout: "pipe", stderr: "pipe" },
    );
    expect(addendum.exitCode).toBe(0);
    const addendumSha = addendum.stdout.toString().trim().split("\n")[0] ?? "";
    expect(addendumSha).toMatch(/^[0-9a-f]{40}$/);
    const original = Bun.spawnSync(["git", "show", `${addendumSha}^:${adrRelative}`], {
      cwd: repoRoot,
      env: gitCleanEnv(),
      stdout: "pipe",
      stderr: "pipe",
    });
    if (original.exitCode === 0) {
      const before = original.stdout.toString();
      expect(current.startsWith(before)).toBe(true);
      expect(current.slice(before.length)).toContain(addendumHeader);
      expect(current.slice(before.length)).toContain("Conditional on merge and exact-final-head proof");
      expect(current.slice(before.length)).toContain("coverage=opencode-runtime");
      expect(current.slice(before.length)).toContain("RS-EXECUTE");
    } else {
      // Shallow clone fallback where parent commit is absent: verify addendum follows original Verification section.
      const idx = current.indexOf(addendumHeader);
      expect(idx).toBeGreaterThan(0);
      expect(current.slice(idx)).toContain("Conditional on merge and exact-final-head proof");
      expect(current.slice(idx)).toContain("coverage=opencode-runtime");
      expect(current.slice(idx)).toContain("RS-EXECUTE");
    }
    expect(current.replace(/\s+/g, " ")).toContain("OpenCode (no `agent_type` in the adapter envelope) as absent-with-reason");
    expect(current).toContain("**Hosted sessions.** The guard is off and seats hold the founder's installation token.");
    expect(current).toContain("**Customer credentials the prefix does not name.**");
    expect(current).toContain("**Unlisted launchers and clients:**");
    expect(current).toContain("**Repository config runs programs.**");
    expect(current).toContain("**A checkout's persisted token.**");
    expect(current).toContain("**The harness timeout.**");
  });
});
