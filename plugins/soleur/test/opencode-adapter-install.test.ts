import "./lib/opencode-host-effect-mock";
import { describe, expect, test } from "bun:test";
import { createHash } from "crypto";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join, resolve } from "path";
import {
  PLUGIN_ROOT_TOKEN,
  openCodeAdapterProblems,
  writeOpenCodeAdapter,
} from "../scripts/sync-opencode-adapter";
import {
  UnparseableConfigError,
  installOpenCodeAdapter,
  installProblems,
  parseRuntimeDocument,
  runtimeAuthorityDigest,
} from "../scripts/install-opencode-adapter";
const { defaultAdapterFreshness } = await import("../opencode/plugin");

function workspace(): { target: string; checkout: string } {
  const base = mkdtempSync(join(tmpdir(), "soleur-opencode-install-"));
  const target = join(base, "config");
  const checkout = join(base, "checkout");
  mkdirSync(target, { recursive: true });
  // A minimal plugin checkout containing the generator's own inputs, so the install never
  // reads the developer's real `plugins/soleur` tree and stays hermetic.
  mkdirSync(join(checkout, "agents", "engineering"), { recursive: true });
  writeFileSync(
    join(checkout, "agents", "engineering", "cto.md"),
    '---\nname: cto\ndescription: "Cross-cutting technical assessment."\nmodel: inherit\n---\n\nCanonical body.\n',
  );
  mkdirSync(join(checkout, "agents", "engineering", "review"), { recursive: true });
  writeFileSync(
    join(checkout, "agents", "engineering", "review", "typescript-reviewer.md"),
    '---\nname: typescript-reviewer\ndescription: "Review TypeScript diffs."\nmodel: inherit\n---\n\nCanonical body.\n',
  );
  mkdirSync(join(checkout, "commands"), { recursive: true });
  writeFileSync(join(checkout, "commands", "go.md"), "---\ndescription: Route\n---\n\nRun $ARGUMENTS.\n");
  mkdirSync(join(checkout, "skills"), { recursive: true });
  writeFileSync(join(checkout, "skills", "plan.md"), "# plan\n");
  // The hook module is a hand-written source file in the generator's namespace, so a checkout
  // without it is not a checkout the generator can call clean. It carries the plugin-root token
  // like every other emitted path.
  mkdirSync(join(checkout, "opencode"), { recursive: true });
  writeFileSync(
    join(checkout, "opencode", "plugin.ts"),
    `const INSTALLED_ROOT = "${PLUGIN_ROOT_TOKEN}";\nexport default { id: "soleur", async setup() {} };\n`,
  );
  mkdirSync(join(checkout, "hooks"), { recursive: true });
  const registrations = [
    "${CLAUDE_PLUGIN_ROOT}/hooks/browser-snapshot-credential-guard.sh",
    "${CLAUDE_PLUGIN_ROOT}/hooks/operator-stage-approval.sh",
    "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/destructive-command-guard.sh\"",
    "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/review-seat-guard.sh\"",
  ];
  writeFileSync(
    join(checkout, "hooks", "hooks.json"),
    `${JSON.stringify(
      {
        hooks: {
          PreToolUse: registrations.map((command) => ({ matcher: "^Bash$", hooks: [{ type: "command", command }] })),
        },
      },
      null,
      2,
    )}\n`,
  );
  for (const name of ["browser-snapshot-credential-guard", "destructive-command-guard", "review-seat-guard"]) {
    writeFileSync(join(checkout, "hooks", `${name}.sh`), "#!/usr/bin/env bash\nexit 0\n");
  }
  expect(writeOpenCodeAdapter(checkout)).toEqual([]);
  return { target, checkout };
}

/** Independent test oracle for the canonical sorted-key private-authority digest; matches `jq -cjS`. */
function authorityDigest(root: string): string {
  const document = JSON.parse(readFileSync(join(root, "opencode", "opencode.json"), "utf-8")) as {
    bashGuards: Array<{ id: string; script: string }>;
    agentClassifications: Array<{ opencodeId: string; canonicalId: string | null; class: string }>;
    defaultPolicy: string;
  };
  const projection = {
    agentClassifications: document.agentClassifications.map(({ canonicalId, class: agentClass, opencodeId }) => ({
      canonicalId,
      class: agentClass,
      opencodeId,
    })),
    bashGuards: document.bashGuards.map(({ id, script }) => ({ id, script })),
    defaultPolicy: document.defaultPolicy,
  };
  return createHash("sha256").update(JSON.stringify(projection), "utf-8").digest("hex");
}

describe("opencode adapter install", () => {
  test("installs the front door into a config dir with no token left anywhere", () => {
    const { target, checkout } = workspace();
    try {
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.written.length).toBeGreaterThan(0);
      expect(existsSync(join(target, "agents", "engineering", "cto.md"))).toBe(true);
      expect(existsSync(join(target, "commands", "go.md"))).toBe(true);
      const stub = readFileSync(join(target, "agents", "engineering", "cto.md"), "utf-8");
      expect(stub).not.toContain(PLUGIN_ROOT_TOKEN);
      // The stub now names a real path the `subagent` tool can read.
      expect(stub).toContain(join(checkout, "agents/engineering/cto.md"));
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("skills point at the canonical checkout; no second skill tree is created to drift", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      // Measurement §2.0: skills register through the `skills` key from the canonical tree.
      // Copying them into the config dir would create a second tree with nothing keeping it
      // in step with the first.
      expect(existsSync(join(target, "skills"))).toBe(false);
      const config = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(config.skills).toEqual([join(checkout, "skills")]);
      expect(config.instructions).toEqual([join(target, "soleur", "INSTRUCTIONS.md")]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("an existing config keeps its keys and its other skill roots", () => {
    const { target, checkout } = workspace();
    try {
      writeFileSync(
        join(target, "opencode.json"),
        `${JSON.stringify({ theme: "tokyonight", skills: ["/home/operator/.local/skills"] }, null, 2)}\n`,
      );
      installOpenCodeAdapter(target, checkout);
      const config = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(config.theme).toBe("tokyonight");
      expect(config.skills).toEqual(["/home/operator/.local/skills", join(checkout, "skills")]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a second install is a no-op", () => {
    const { target, checkout } = workspace();
    try {
      expect(installOpenCodeAdapter(target, checkout).written.length).toBeGreaterThan(0);
      expect(installOpenCodeAdapter(target, checkout).written).toEqual([]);
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("the hook module lands in OpenCode's plugin discovery dir with the token resolved", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      // Measurement §6.6: `<configdir>/plugins/*.ts` loads with no config entry, so the module
      // must be there — not inside `soleur/`, which is only an instructions location — and its
      // name carries the namespace so it cannot collide with an operator's own plugin file.
      const module = readFileSync(join(target, "plugins", "soleur-plugin.ts"), "utf-8");
      expect(module).not.toContain(PLUGIN_ROOT_TOKEN);
      // The installed copy sits at `<configdir>/plugins/`, so its own parent is not the
      // checkout: only the resolved token can point at the guard scripts.
      expect(module).toContain(checkout);
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("--check is read-only: it reports the un-installed target without creating it", () => {
    const { target, checkout } = workspace();
    try {
      const problems = installProblems(target, checkout);
      expect(problems.length).toBeGreaterThan(0);
      expect(problems).toContain("MISSING: agents/engineering/cto.md");
      expect(existsSync(join(target, "agents"))).toBe(false);
      expect(existsSync(join(target, "opencode.json"))).toBe(false);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("--check names a config that drifted away from the install", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const path = join(target, "agents", "engineering", "cto.md");
      writeFileSync(path, readFileSync(path, "utf-8").replace("mode: subagent", "mode: primary"));
      expect(installProblems(target, checkout)).toEqual(["STALE: agents/engineering/cto.md"]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a missing review agent stub is MISSING, and reinstall restores it", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const stub = join(target, "agents", "engineering", "review", "typescript-reviewer.md");
      rmSync(stub);
      expect(installProblems(target, checkout)).toContain(
        "MISSING: agents/engineering/review/typescript-reviewer.md",
      );
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.written).toContain("agents/engineering/review/typescript-reviewer.md");
      expect(existsSync(stub)).toBe(true);
      expect(readFileSync(stub, "utf-8")).toContain("mode: subagent");
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a review agent stub that drifted to mode: primary is STALE and reinstall restores mode: subagent", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const stub = join(target, "agents", "engineering", "review", "typescript-reviewer.md");
      writeFileSync(stub, readFileSync(stub, "utf-8").replace("mode: subagent", "mode: primary"));
      expect(installProblems(target, checkout)).toEqual([
        "STALE: agents/engineering/review/typescript-reviewer.md",
      ]);
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.written).toContain("agents/engineering/review/typescript-reviewer.md");
      expect(readFileSync(stub, "utf-8")).toContain("mode: subagent");
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a stale installed hook module and instructions file are STALE and restored", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      writeFileSync(join(target, "soleur", "INSTRUCTIONS.md"), "stale instructions\n");
      writeFileSync(join(target, "plugins", "soleur-plugin.ts"), "// stale plugin\n");
      const problems = installProblems(target, checkout);
      expect(problems).toContain("STALE: soleur/INSTRUCTIONS.md");
      expect(problems).toContain("STALE: plugins/soleur-plugin.ts");
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.written).toContain("soleur/INSTRUCTIONS.md");
      expect(result.written).toContain("plugins/soleur-plugin.ts");
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("two simultaneously missing agent stubs are both reported and restored", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      rmSync(join(target, "agents", "engineering", "cto.md"));
      rmSync(join(target, "agents", "engineering", "review", "typescript-reviewer.md"));
      const problems = installProblems(target, checkout);
      expect(problems).toContain("MISSING: agents/engineering/cto.md");
      expect(problems).toContain("MISSING: agents/engineering/review/typescript-reviewer.md");
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.written).toContain("agents/engineering/cto.md");
      expect(result.written).toContain("agents/engineering/review/typescript-reviewer.md");
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a stale config entry pointing at another Soleur root is pruned while operator entries survive", () => {
    const { target, checkout } = workspace();
    try {
      const oldRoot = join(target, "..", "old-checkout");
      mkdirSync(join(oldRoot, ".claude-plugin"), { recursive: true });
      writeFileSync(join(oldRoot, ".claude-plugin", "plugin.json"), JSON.stringify({ name: "soleur" }));
      writeFileSync(
        join(target, "opencode.json"),
        JSON.stringify(
          {
            theme: "tokyonight",
            skills: ["/home/operator/.local/skills", join(oldRoot, "skills")],
            instructions: [join(oldRoot, "opencode", "INSTRUCTIONS.md"), "/home/operator/extra.md"],
          },
          null,
          2,
        ),
      );
      installOpenCodeAdapter(target, checkout);
      const config = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(config.theme).toBe("tokyonight");
      expect(config.skills).toEqual(["/home/operator/.local/skills", join(checkout, "skills")]);
      expect(config.instructions).toEqual(["/home/operator/extra.md", join(target, "soleur", "INSTRUCTIONS.md")]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("an old-root generated stub whose canonical agent is gone is EXTRA and removed", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const stale = join(target, "agents", "engineering", "retired.md");
      writeFileSync(
        stale,
        `---\nmode: subagent\ndescription: "retired"\n---\n\nStub for the canonical agent \`soleur:engineering:retired\`. Read and follow the canonical agent definition at \`/old/checkout/agents/engineering/retired.md\`.\n`,
      );
      expect(installProblems(target, checkout)).toContain("EXTRA: agents/engineering/retired.md");
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.removed).toContain("agents/engineering/retired.md");
      expect(existsSync(stale)).toBe(false);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });
});

describe("opencode adapter install — an unparseable operator config is refused, not replaced (review fix, 2026-10-19)", () => {
  // The write path used to fold "missing" and "unparseable" into `{}`, so an operator's config
  // with JSONC comments, a syntax error or a torn write was replaced by the fragment alone —
  // every key gone, and the install reported success.
  test("a config with JSONC comments is refused, left byte-for-byte, and nothing else is written", () => {
    const { target, checkout } = workspace();
    try {
      const configPath = join(target, "opencode.json");
      const original = '{\n  // operator comment\n  "theme": "tokyonight"\n}\n';
      writeFileSync(configPath, original);
      expect(() => installOpenCodeAdapter(target, checkout)).toThrow(UnparseableConfigError);
      expect(readFileSync(configPath, "utf-8")).toBe(original);
      expect(existsSync(join(target, "agents"))).toBe(false);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("the refusal names the path and the remedy", () => {
    const { target, checkout } = workspace();
    try {
      const configPath = join(target, "opencode.json");
      writeFileSync(configPath, "{ not json");
      let message = "";
      try {
        installOpenCodeAdapter(target, checkout);
      } catch (error) {
        message = String(error);
      }
      expect(message).toContain(configPath);
      expect(message).toContain("--force");
      expect(message).toContain("backup");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("--force replaces it, and the previous bytes survive in a timestamped backup", () => {
    const { target, checkout } = workspace();
    try {
      const configPath = join(target, "opencode.json");
      const original = "{ not json";
      writeFileSync(configPath, original);
      const result = installOpenCodeAdapter(target, checkout, { force: true });
      expect(result.written).toContain("opencode.json");
      const backups = readdirSync(target).filter((name) => name.startsWith("opencode.json.bak-"));
      expect(backups.length).toBe(1);
      expect(readFileSync(join(target, backups[0]), "utf-8")).toBe(original);
      expect((JSON.parse(readFileSync(configPath, "utf-8")) as { skills: string[] }).skills).toEqual([
        join(checkout, "skills"),
      ]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("--check throws rather than mutating an unparseable config", () => {
    const { target, checkout } = workspace();
    try {
      const configPath = join(target, "opencode.json");
      const original = "{ /* comments */ }";
      writeFileSync(configPath, original);
      expect(() => installProblems(target, checkout)).toThrow(UnparseableConfigError);
      expect(readFileSync(configPath, "utf-8")).toBe(original);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });
});

describe("opencode adapter install — stale generated files are swept (review fix, 2026-10-19)", () => {
  test("a stub whose canonical agent no longer exists is EXTRA, then removed on install", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const canonical = readFileSync(join(target, "agents", "engineering", "cto.md"), "utf-8");
      const stale = join(target, "agents", "engineering", "retired.md");
      writeFileSync(stale, canonical.replace("engineering/cto.md", "engineering/retired.md"));
      expect(installProblems(target, checkout)).toContain("EXTRA: agents/engineering/retired.md");
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.removed).toContain("agents/engineering/retired.md");
      expect(existsSync(stale)).toBe(false);
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("an operator's own command or agent in a shared root is never removed or reported", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      writeFileSync(join(target, "commands", "mine.md"), "---\ndescription: operator's own\n---\n\nDo my thing.\n");
      writeFileSync(
        join(target, "agents", "mine.md"),
        "---\nmode: subagent\ndescription: operator's own\n---\n\nBody.\n",
      );
      const result = installOpenCodeAdapter(target, checkout);
      expect(result.removed).toEqual([]);
      expect(existsSync(join(target, "commands", "mine.md"))).toBe(true);
      expect(existsSync(join(target, "agents", "mine.md"))).toBe(true);
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a stale file in the exclusive `soleur/` namespace is EXTRA without needing a signature", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      writeFileSync(join(target, "soleur", "old-notes.md"), "anything\n");
      expect(installProblems(target, checkout)).toContain("EXTRA: soleur/old-notes.md");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });
});

describe("opencode freshness gate in canonical commands/go.md (issue #14189)", () => {
  const pluginRoot = resolve(import.meta.dir, "..");
  const goMd = readFileSync(join(pluginRoot, "commands", "go.md"), "utf-8");
  const start = goMd.indexOf("# OpenCode adapter freshness gate");
  const end = goMd.indexOf("\n```", start);
  const gate = goMd.slice(start, end);

  function runGate(home: string, verified = true): { status: number | null; out: string } {
    const script = [
      `ROOT='${pluginRoot}'`,
      `VERIFIED=${verified ? "true" : "false"}`,
      `export HOME='${home}'`,
      `export XDG_CONFIG_HOME='${join(home, ".config")}'`,
      `export OPENCODE=1`,
      gate,
    ].join("\n");
    const proc = Bun.spawnSync(["bash", "-c", script], {
      env: { ...process.env, HOME: home },
      stdout: "pipe",
      stderr: "pipe",
    });
    return { status: proc.exitCode, out: `${proc.stdout.toString()}${proc.stderr.toString()}` };
  }

  test("a clean install continues silently; a stale one refreshes and stops routing; a refusal prints the installer output", () => {
    const home = mkdtempSync(join(tmpdir(), "opencode-gate-"));
    const target = join(home, ".config", "opencode");
    try {
      installOpenCodeAdapter(target, pluginRoot);
      expect(runGate(home)).toEqual({ status: 0, out: "" });

      const stub = join(target, "agents", "engineering", "review", "typescript-reviewer.md");
      rmSync(stub);
      const stale = runGate(home);
      expect(stale.status).toBe(0);
      expect(stale.out).toContain("SOLEUR_OPENCODE_ADAPTER refreshed=1");
      expect(stale.out).toContain("SOLEUR_OPENCODE_ADAPTER_STOP");
      expect(stale.out).toContain("refresh");
      expect(stale.out).not.toMatch(/soleur:go|\/go\b/);
      expect(existsSync(stub)).toBe(true);

      writeFileSync(join(target, "opencode.json"), "{ broken");
      const refused = runGate(home);
      expect(refused.status).toBe(0);
      expect(refused.out).toContain("SOLEUR_OPENCODE_ADAPTER refreshed=0 reason=refused");
      expect(refused.out).toContain("Refusing to overwrite");
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });

  test("an unverified plugin root fails closed with a root-unverified stop marker", () => {
    const home = mkdtempSync(join(tmpdir(), "opencode-gate-root-"));
    try {
      const result = runGate(home, false);
      expect(result.status).toBe(0);
      expect(result.out).toContain("SOLEUR_OPENCODE_ADAPTER refreshed=0 reason=root-unverified");
      expect(result.out).toContain("SOLEUR_OPENCODE_ADAPTER_STOP");
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });
});

describe("opencode adapter install — vendored payload mode (npm distribution)", () => {
  test("vendorPayload mirrors PAYLOAD_DIRS into <target>/soleur/ and resolves tokens to that durable copy", () => {
    const { target, checkout } = workspace();
    try {
      mkdirSync(join(checkout, "scripts"), { recursive: true });
      writeFileSync(join(checkout, "scripts", "guard.sh"), "#!/usr/bin/env bash\necho ok\n");
      mkdirSync(join(checkout, "lib"), { recursive: true });
      writeFileSync(join(checkout, "lib", "helper.ts"), "export const x = 1;\n");
      mkdirSync(join(checkout, ".claude-plugin"), { recursive: true });
      writeFileSync(join(checkout, ".claude-plugin", "plugin.json"), '{"name":"soleur"}\n');

      const result = installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      expect(result.written).toContain("soleur/.soleur-vendored.json");
      expect(result.written).toContain("soleur/skills/plan.md");
      expect(result.written).toContain("soleur/scripts/guard.sh");

      const vendoredRoot = join(target, "soleur");
      const config = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(config.skills).toEqual([join(vendoredRoot, "skills")]);

      const stub = readFileSync(join(target, "agents", "engineering", "cto.md"), "utf-8");
      expect(stub).toContain(join(vendoredRoot, "agents/engineering/cto.md"));
      expect(stub).not.toContain(checkout);

      // Even after the ephemeral npx cache (`checkout`) is deleted, every referenced file still
      // exists. File presence is not freshness proof: enhanced coverage remains unverified until
      // an independent authority root or expected digest is supplied.
      rmSync(checkout, { recursive: true, force: true });
      expect(installProblems(target, vendoredRoot)).toEqual([
        "AUTHORITY-UNVERIFIED: opencode/opencode.json reason=authority-unverified",
      ]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });
});

describe("opencode adapter install — runtime authority and independent freshness", () => {
  test("checkout install preserves the source document and strips private authority from operator config", () => {
    const { target, checkout } = workspace();
    try {
      const sourcePath = join(checkout, "opencode", "opencode.json");
      const sourceBefore = readFileSync(sourcePath, "utf-8");
      writeFileSync(
        join(target, "opencode.json"),
        `${JSON.stringify(
          {
            theme: "tokyonight",
            skills: ["/home/operator/.local/skills"],
            bashGuards: [{ id: "operator-injected", script: "hooks/operator-injected.sh" }],
            agentClassifications: [{ opencodeId: "custom", canonicalId: null, class: "review" }],
            defaultPolicy: "allow",
          },
          null,
          2,
        )}\n`,
      );

      installOpenCodeAdapter(target, checkout);

      expect(readFileSync(sourcePath, "utf-8")).toBe(sourceBefore);
      const config = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(config.theme).toBe("tokyonight");
      expect(config.skills).toContain("/home/operator/.local/skills");
      expect(config).not.toHaveProperty("bashGuards");
      expect(config).not.toHaveProperty("agentClassifications");
      expect(config).not.toHaveProperty("defaultPolicy");
      expect(installProblems(target, checkout)).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a missing source runtime document is MISSING", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      rmSync(join(checkout, "opencode", "opencode.json"));
      expect(installProblems(target, checkout)).toContain("MISSING: opencode/opencode.json");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("malformed and semantically invalid source documents are INVALID", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const sourcePath = join(checkout, "opencode", "opencode.json");
      const sourceBefore = readFileSync(sourcePath, "utf-8");
      writeFileSync(sourcePath, "{ not json\n");
      expect(installProblems(target, checkout)).toContain("INVALID: opencode/opencode.json");

      const invalid = JSON.parse(sourceBefore);
      invalid.defaultPolicy = "allow";
      writeFileSync(sourcePath, `${JSON.stringify(invalid, null, 2)}\n`);
      expect(installProblems(target, checkout)).toContain("INVALID: opencode/opencode.json");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("a valid-shaped but stale authority tuple sequence is STALE", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout);
      const sourcePath = join(checkout, "opencode", "opencode.json");
      const document = JSON.parse(readFileSync(sourcePath, "utf-8"));
      const classifications = document.agentClassifications;
      [classifications[0], classifications[1]] = [classifications[1], classifications[0]];
      writeFileSync(sourcePath, `${JSON.stringify(document, null, 2)}\n`);
      expect(installProblems(target, checkout)).toContain("STALE: opencode/opencode.json");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("vendored runtime bytes resolve to the durable root without source or target leakage", () => {
    const { target, checkout } = workspace();
    try {
      const sourcePath = join(checkout, "opencode", "opencode.json");
      const sourceBefore = readFileSync(sourcePath, "utf-8");
      installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");
      const installed = readFileSync(join(vendoredRoot, "opencode", "opencode.json"), "utf-8");

      expect(installed).toContain(join(vendoredRoot, "skills"));
      expect(installed).not.toContain(PLUGIN_ROOT_TOKEN);
      expect(installed).not.toContain(checkout);
      expect(readFileSync(sourcePath, "utf-8")).toBe(sourceBefore);
      expect(sourceBefore).not.toContain(target);
      const operatorConfig = JSON.parse(readFileSync(join(target, "opencode.json"), "utf-8"));
      expect(operatorConfig).not.toHaveProperty("bashGuards");
      expect(operatorConfig).not.toHaveProperty("agentClassifications");
      expect(operatorConfig).not.toHaveProperty("defaultPolicy");
      expect(installProblems(target, checkout, { vendorPayload: true })).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("vendored freshness requires independent authority and accepts either independent proof", () => {
    const { target, checkout } = workspace();
    try {
      const authority = join(target, "..", "authority");
      cpSync(checkout, authority, { recursive: true });
      installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");
      rmSync(checkout, { recursive: true, force: true });

      expect(installProblems(target, vendoredRoot)).toEqual([
        "AUTHORITY-UNVERIFIED: opencode/opencode.json reason=authority-unverified",
      ]);
      expect(installProblems(target, vendoredRoot, { authorityRoot: vendoredRoot })).toEqual([
        "AUTHORITY-UNVERIFIED: opencode/opencode.json reason=authority-unverified",
        "INVALID: opencode/opencode.json reason=authority-root",
      ]);
      expect(installProblems(target, vendoredRoot, { authorityRoot: authority })).toEqual([]);
      expect(installProblems(target, vendoredRoot, { expectedAuthorityDigest: authorityDigest(authority) })).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("symlink-alias or non-independent --authority-root fails closed and invalid canonical input does not throw", () => {
    const { target, checkout } = workspace();
    try {
      installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");
      const alias = join(target, "..", "vendored-alias");
      symlinkSync(vendoredRoot, alias);

      expect(installProblems(target, vendoredRoot, { authorityRoot: alias })).toContain(
        "INVALID: opencode/opencode.json reason=authority-root",
      );
      expect(installProblems(target, checkout, { authorityRoot: checkout })).toContain(
        "INVALID: opencode/opencode.json reason=authority-root",
      );

      // Invalid canonical hooks.json returns reason=canonical-input cleanly instead of throwing
      writeFileSync(join(checkout, "hooks", "hooks.json"), "{ broken\n");
      expect(installProblems(target, checkout)).toEqual([
        "INVALID: opencode/opencode.json reason=canonical-input",
      ]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("runtimeAuthorityDigest matches seat-guard-preflight authority digest and default XDG tool-surface stays drift-free", async () => {
    const { target, checkout } = workspace();
    const stateDir = join(target, "..", "xdg-state");
    const registryPath = join(target, "..", "registry.json");
    const priorXdg = process.env["XDG_STATE_HOME"];
    const priorSurface = process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
    try {
      mkdirSync(join(checkout, ".claude-plugin"), { recursive: true });
      const doc = parseRuntimeDocument(readFileSync(join(checkout, "opencode", "opencode.json"), "utf-8"));
      const manifestAgents = doc.agentClassifications
        .filter((c) => c.canonicalId !== null)
        .map((c) => ({
          id: c.canonicalId,
          path: `agents/${c.opencodeId}.md`,
          name: c.opencodeId.split("/").pop(),
          description: "Fixture",
          model: "inherit",
        }));
      writeFileSync(
        join(checkout, ".claude-plugin", "agents.manifest.json"),
        `${JSON.stringify({ schemaVersion: 1, plugin: "soleur", count: manifestAgents.length, agents: manifestAgents }, null, 2)}\n`,
      );
      writeFileSync(
        registryPath,
        JSON.stringify(
          doc.agentClassifications.map((c) => ({
            id: c.opencodeId,
            mode: c.class === "main" || c.class === "internal-non-review" ? "primary" : "subagent",
            hidden: c.class === "internal-non-review",
          })),
        ),
      );
      installOpenCodeAdapter(target, checkout);

      // Simulate plugin setup writing default XDG tool-surface.json (outside opencode/)
      process.env["XDG_STATE_HOME"] = stateDir;
      delete process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
      const { createSetup } = await import("../opencode/plugin");
      const noopCtx = {
        location: { directory: target },
        app: { version: "2.6.6" },
        permission: { async hook() {} },
        tool: { async hook() {} },
        session: { async hook() {} },
        event: {
          async *subscribe() {
            // no events
          },
        },
      };
      await createSetup(undefined, checkout, () => {}, () => {}, () => ({ status: "clean" }))(noopCtx);

      // Generator and installer checks remain completely clean (no EXTRA: opencode/tool-surface.json)
      expect(openCodeAdapterProblems(checkout)).toEqual([]);
      expect(installProblems(target, checkout)).toEqual([]);

      const tsDigest = runtimeAuthorityDigest(doc);
      const preflight = join(resolve(import.meta.dir, ".."), "skills", "review", "scripts", "seat-guard-preflight.sh");
      const env = { ...process.env, OPENCODE: "1", XDG_STATE_HOME: stateDir };
      delete env["CLAUDECODE"];
      delete env["SOLEUR_DISABLE_REVIEW_SEAT_GUARD"];
      const proc = Bun.spawnSync(
        [
          "bash",
          preflight,
          "--loaded-root",
          checkout,
          "--expected-authority-digest",
          tsDigest,
          "--registry-file",
          registryPath,
        ],
        { cwd: target, env, stdout: "pipe", stderr: "pipe" },
      );
      expect(proc.exitCode, proc.stderr.toString()).toBe(0);
      const line = proc.stdout.toString().trim();
      expect(line).toContain("SEAT_GUARD_ACTIVE coverage=opencode-runtime");
      expect(line).toContain(`authority=${tsDigest}`);
    } finally {
      if (priorXdg === undefined) delete process.env["XDG_STATE_HOME"];
      else process.env["XDG_STATE_HOME"] = priorXdg;
      if (priorSurface === undefined) delete process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
      else process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"] = priorSurface;
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("jointly stale source and installed copies fail against fresh independent authority", () => {
    const { target, checkout } = workspace();
    try {
      const authority = join(target, "..", "authority");
      cpSync(checkout, authority, { recursive: true });
      const agentPath = join(checkout, "agents", "engineering", "review", "stale-reviewer.md");
      writeFileSync(
        agentPath,
        '---\nname: stale-reviewer\ndescription: "Stale review authority."\nmodel: inherit\n---\n\nCanonical body.\n',
      );
      expect(writeOpenCodeAdapter(checkout)).toEqual([]);
      installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");

      expect(installProblems(target, vendoredRoot, { authorityRoot: authority })).toContain(
        "STALE: opencode/opencode.json reason=authority-mismatch",
      );
      expect(installProblems(target, vendoredRoot, { expectedAuthorityDigest: authorityDigest(authority) })).toContain(
        "STALE: opencode/opencode.json reason=authority-mismatch",
      );

      installOpenCodeAdapter(target, authority, { vendorPayload: true });
      expect(installProblems(target, vendoredRoot, { authorityRoot: authority })).toEqual([]);
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });

  test("plugin freshness does not reinstall and claim refresh for authority-unverified vendoring", () => {
    const target = mkdtempSync(join(tmpdir(), "soleur-opencode-freshness-"));
    const pluginRoot = resolve(import.meta.dir, "..");
    try {
      installOpenCodeAdapter(target, pluginRoot, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");
      const result = defaultAdapterFreshness(vendoredRoot, target);
      expect(result.status).toBe("failed");
      expect(result.detail).toContain("authority-unverified");
    } finally {
      rmSync(target, { recursive: true, force: true });
    }
  });

  test("CLI authority flags prove a vendored check without reading the ephemeral source", () => {
    const { target, checkout } = workspace();
    const installer = join(resolve(import.meta.dir, ".."), "scripts", "install-opencode-adapter.ts");
    try {
      const authority = join(target, "..", "authority");
      cpSync(checkout, authority, { recursive: true });
      installOpenCodeAdapter(target, checkout, { vendorPayload: true });
      const vendoredRoot = join(target, "soleur");
      rmSync(checkout, { recursive: true, force: true });
      const run = (extra: string[]) =>
        Bun.spawnSync(["bun", installer, "--check", "--target", target, "--plugin-root", vendoredRoot, ...extra], {
          stdout: "pipe",
          stderr: "pipe",
        });

      const missing = run([]);
      expect(missing.exitCode).toBe(1);
      expect(`${missing.stdout}${missing.stderr}`).toContain("reason=authority-unverified");
      const rooted = run(["--authority-root", authority]);
      expect(rooted.exitCode).toBe(0);
      expect(rooted.stdout.toString()).toContain("opencode-install ok");
      const digested = run(["--expected-authority-digest", authorityDigest(authority)]);
      expect(digested.exitCode).toBe(0);
      expect(digested.stdout.toString()).toContain("opencode-install ok");
    } finally {
      rmSync(join(target, ".."), { recursive: true, force: true });
    }
  });
});

