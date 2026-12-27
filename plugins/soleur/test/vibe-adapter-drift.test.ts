import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { EXPECTED_SOLEUR_AGENT_COUNT } from "../lib/agent-registry";
import { walkAgents } from "../scripts/sync-opencode-adapter";
import {
  ADAPTER_SOURCE_FILES,
  MAX_VIBE_DESCRIPTION_CHARS,
  MAX_VIBE_INSTRUCTIONS_CHARS,
  compactVibeDescription,
  expectedVibeAdapter,
  vibeAdapterProblems,
  writeVibeAdapter,
} from "../scripts/sync-vibe-adapter";
import {
  VIBE_SOURCE_MARKER,
  installProblems,
  installVibeAdapter,
  pathContains,
} from "../scripts/install-vibe-adapter";

const PLUGIN_ROOT = resolve(dirname(import.meta.filename), "..");
const SYNC_SCRIPT = join(PLUGIN_ROOT, "scripts", "sync-vibe-adapter.ts");
const INSTALL_SCRIPT = join(PLUGIN_ROOT, "scripts", "install-vibe-adapter.ts");

function makeFixturePluginRoot(agents: Array<{ rel: string; description: string; body: string }>): string {
  const root = mkdtempSync(join(tmpdir(), "soleur-vibe-fixture-"));
  mkdirSync(join(root, ".claude-plugin"), { recursive: true });
  mkdirSync(join(root, "commands"), { recursive: true });
  mkdirSync(join(root, "hooks"), { recursive: true });
  mkdirSync(join(root, "lib"), { recursive: true });
  mkdirSync(join(root, "scripts"), { recursive: true });
  mkdirSync(join(root, "vibe"), { recursive: true });
  writeFileSync(join(root, ".claude-plugin", "plugin.json"), JSON.stringify({ name: "soleur" }));
  writeFileSync(join(root, "commands", "go.md"), "# Go command\n");
  writeFileSync(join(root, "commands", "help.md"), "# Help command\n");
  writeFileSync(join(root, "commands", "sync.md"), "# Sync command\n");
  writeFileSync(join(root, "hooks", "hooks.json"), JSON.stringify({ hooks: { PreToolUse: [] } }));
  writeFileSync(join(root, "vibe", "INSTRUCTIONS.md"), "# Vibe Instructions\n\n## Tools\n");
  writeFileSync(join(root, "vibe", "vibe-hook-bridge.sh"), "#!/usr/bin/env bash\nexit 0\n", { mode: 0o755 });

  for (const skill of ["go", "help", "sync", "plan"]) {
    mkdirSync(join(root, "skills", skill), { recursive: true });
    const invocable = skill === "plan" ? "" : "user-invocable: false\n";
    // Include Devin's `run_subagent` in canonical go/help/sync so the test proves the Vibe installer replaces it.
    const body = skill === "plan" ? `# ${skill}\n` : `# ${skill}\nUse run_subagent on Devin.\n`;
    writeFileSync(
      join(root, "skills", skill, "SKILL.md"),
      `---\nname: ${skill}\ndescription: "Skill ${skill}"\n${invocable}---\n${body}`,
    );
  }

  for (const agent of agents) {
    const full = join(root, "agents", agent.rel);
    mkdirSync(dirname(full), { recursive: true });
    writeFileSync(
      full,
      `---\nname: ${agent.rel.replace(/\.md$/, "")}\ndescription: ${JSON.stringify(agent.description)}\nmodel: sonnet\n---\n\n${agent.body}\n`,
    );
  }
  return root;
}

describe("Guard 1 — sync-vibe-adapter drift & schema validation", () => {
  test("committed plugins/soleur/vibe tree is zero-drift and passes --check", () => {
    expect(vibeAdapterProblems(PLUGIN_ROOT)).toEqual([]);
    const run = spawnSync("bun", [SYNC_SCRIPT, "--check"], { encoding: "utf-8" });
    expect(run.status).toBe(0);
    expect(run.stdout.trim()).toBe("vibe-adapter ok");
  });

  test("emits all 70 canonical agents with valid strict TOML, compacted descriptions, no active_model, and no machine paths", () => {
    const expected = expectedVibeAdapter(PLUGIN_ROOT);
    const agentFiles = [...expected.keys()].filter((k) => k.startsWith("vibe/ai.mistral.vibe/agents/") && k.endsWith(".toml"));
    expect(agentFiles.length).toBe(EXPECTED_SOLEUR_AGENT_COUNT);
    expect(agentFiles.length).toBe(walkAgents(PLUGIN_ROOT).length);

    for (const key of agentFiles) {
      const content = expected.get(key)!;
      expect(content).not.toContain(PLUGIN_ROOT);
      const parsed = Bun.TOML.parse(content) as Record<string, unknown>;
      expect(parsed.schema_version).toBe(1);
      expect(parsed.agent_type).toBe("subagent");
      expect(typeof parsed.description).toBe("string");
      const desc = parsed.description as string;
      expect(desc.length).toBeGreaterThan(0);
      expect(desc.length).toBeLessThanOrEqual(MAX_VIBE_DESCRIPTION_CHARS);
      expect(parsed.active_model).toBeUndefined();
      expect(parsed.disabled_tools).toEqual(["task"]);
      expect(typeof parsed.instructions).toBe("string");
      expect((parsed.instructions as string).length).toBeLessThanOrEqual(MAX_VIBE_INSTRUCTIONS_CHARS);
    }

    const manifestRaw = expected.get("vibe/plugin.json")!;
    const manifest = JSON.parse(manifestRaw) as Record<string, unknown>;
    expect(manifest.$schema).toBe("https://agent-plugins.org/schemas/1.0.0/plugin.schema.json");
    expect(manifest.name).toBe("soleur");
    expect(manifest.version).toBeUndefined();
  });

  test("compactVibeDescription deterministically bounds descriptions > 300 chars", () => {
    const longDesc = "Reviews architecture and security boundaries. ".repeat(15);
    expect(longDesc.length).toBeGreaterThan(MAX_VIBE_DESCRIPTION_CHARS);
    const compacted = compactVibeDescription(longDesc);
    expect(compacted.length).toBeLessThanOrEqual(MAX_VIBE_DESCRIPTION_CHARS);
    expect(compacted.length).toBeGreaterThan(0);
    expect(compactVibeDescription(longDesc)).toBe(compacted);
  });

  test("Guard 1 Mutation #1/#3/#4/#5 + EXTRA pruning + CLI exit 1 on drift", () => {
    const root = makeFixturePluginRoot([
      { rel: "engineering/cto.md", description: "Technical architecture advisor", body: "Act as CTO." },
      { rel: "product/cpo.md", description: "Product strategy leader. ".repeat(20), body: "Act as CPO." },
    ]);
    try {
      expect(writeVibeAdapter(root)).toEqual([]);
      // Mutation #5 (must-PASS non-canonical 2-agent fixture)
      const ok = spawnSync("bun", [SYNC_SCRIPT, "--root", root, "--check"], { encoding: "utf-8" });
      expect(ok.status).toBe(0);
      expect(ok.stdout.trim()).toBe("vibe-adapter ok");

      // Mutation #1: hand-edit generated agent TOML -> DRIFT & CLI exit 1
      const ctoToml = join(root, "vibe", "ai.mistral.vibe", "agents", "engineering-cto.toml");
      writeFileSync(ctoToml, `${readFileSync(ctoToml, "utf-8")}\n# tampered\n`);
      expect(vibeAdapterProblems(root)).toContain("DRIFT: vibe/ai.mistral.vibe/agents/engineering-cto.toml");
      const driftCli = spawnSync("bun", [SYNC_SCRIPT, "--root", root, "--check"], { encoding: "utf-8" });
      expect(driftCli.status).toBe(1);

      // EXTRA stray file detected & pruned on re-sync
      expect(writeVibeAdapter(root)).toEqual([]);
      const stray = join(root, "vibe", "ai.mistral.vibe", "agents", "stale-ghost.toml");
      writeFileSync(stray, "# stray\n");
      expect(vibeAdapterProblems(root)).toContain("EXTRA: vibe/ai.mistral.vibe/agents/stale-ghost.toml");
      expect(writeVibeAdapter(root)).toEqual([]);
      expect(existsSync(stray)).toBe(false);

      // Mutation #3: add a new canonical agent with >300 char description without re-sync
      mkdirSync(join(root, "agents", "finance"), { recursive: true });
      writeFileSync(
        join(root, "agents", "finance", "cfo.md"),
        `---\nname: cfo\ndescription: ${JSON.stringify("Financial oversight and budgeting. ".repeat(15))}\nmodel: sonnet\n---\n\nAct as CFO.\n`,
      );
      expect(vibeAdapterProblems(root)).toContain("MISSING: vibe/ai.mistral.vibe/agents/finance-cfo.toml");

      // Mutation #4: delete EVERY ADAPTER_SOURCE_FILES entry -> MISSING-SOURCE
      expect(writeVibeAdapter(root)).toEqual([]);
      for (const src of ADAPTER_SOURCE_FILES) {
        const full = join(root, src);
        const saved = readFileSync(full, "utf-8");
        rmSync(full);
        expect(vibeAdapterProblems(root)).toContain(`MISSING-SOURCE: ${src}`);
        writeFileSync(full, saved, { mode: src.endsWith(".sh") ? 0o755 : 0o644 });
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("Guard 1 Mutation #2: empty agents tree fails (dispatch vacuity)", () => {
    const root = makeFixturePluginRoot([]);
    mkdirSync(join(root, "agents"), { recursive: true });
    try {
      expect(() => expectedVibeAdapter(root)).toThrow(/no canonical agents/i);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("unknown CLI flag exits 2", () => {
    const bad = spawnSync("bun", [SYNC_SCRIPT, "--unknown-flag"], { encoding: "utf-8" });
    expect(bad.status).toBe(2);
  });
});

describe("Guard 3 — install-vibe-adapter containment, safety & freshness", () => {
  test("Guard 3 Mutation #1/#2/#3/#4/#5 + exec bits + EXTRA pruning + vibe/INSTRUCTIONS.md layout", () => {
    const root = makeFixturePluginRoot([
      { rel: "engineering/cto.md", description: "Technical architecture advisor", body: "Act as CTO." },
    ]);
    const target = mkdtempSync(join(tmpdir(), "soleur-vibe-target-"));
    const outside = mkdtempSync(join(tmpdir(), "soleur-vibe-outside-"));
    writeFileSync(join(outside, "escape.txt"), "outside");

    try {
      expect(writeVibeAdapter(root)).toEqual([]);

      // Mutation #3: empty target fails --check
      expect(installProblems(target, root).some((p) => p.startsWith("MISSING:"))).toBe(true);

      // Mutation #5: clean install -> --check passes, go/help/sync flipped, canonical untouched
      installVibeAdapter(target, root);
      const checkOk = spawnSync("bun", [INSTALL_SCRIPT, "--target", target, "--plugin-root", root, "--check"], {
        encoding: "utf-8",
      });
      expect(checkOk.status).toBe(0);
      expect(checkOk.stdout.trim()).toBe("vibe-install ok");

      // Consistent layout: vibe/INSTRUCTIONS.md preserved and vibe-hook-bridge.sh executable
      expect(existsSync(join(target, "vibe", "INSTRUCTIONS.md"))).toBe(true);
      expect((statSync(join(target, "vibe-hook-bridge.sh")).mode & 0o111) !== 0).toBe(true);

      // Committed agent TOMLs use thin pointer stubs (no duplicated canonical prose in git),
      // while materialized agent TOMLs inline the full canonical agent body.
      const committedCto = Bun.TOML.parse(
        readFileSync(join(root, "vibe", "ai.mistral.vibe", "agents", "engineering-cto.toml"), "utf-8"),
      ) as Record<string, unknown>;
      expect(String(committedCto.instructions)).toContain("canonical definition: agents/engineering/cto.md");
      expect(String(committedCto.instructions)).not.toContain("Act as CTO.");
      const installedCto = Bun.TOML.parse(
        readFileSync(join(target, "ai.mistral.vibe", "agents", "engineering-cto.toml"), "utf-8"),
      ) as Record<string, unknown>;
      expect(String(installedCto.instructions)).toContain("Act as CTO.");
      expect(String(installedCto.instructions)).not.toContain("canonical definition:");

      // Stripping +x on an executable file is detected as STALE
      chmodSync(join(target, "vibe-hook-bridge.sh"), 0o644);
      expect(installProblems(target, root)).toContain("STALE: vibe-hook-bridge.sh");
      installVibeAdapter(target, root);

      // Source provenance recorded
      const sourceMeta = JSON.parse(readFileSync(join(target, VIBE_SOURCE_MARKER), "utf-8")) as { sourceRoot: string };
      expect(sourceMeta.sourceRoot).toBe(realpathSync(root));

      // Materialized go/help/sync are Vibe shims with user-invocable: true; canonical stays false + Devin body
      for (const name of ["go", "help", "sync"]) {
        const installedSkill = readFileSync(join(target, "skills", name, "SKILL.md"), "utf-8");
        expect(installedSkill).toContain("user-invocable: true");
        expect(installedSkill).toContain("vibe/INSTRUCTIONS.md");
        expect(installedSkill).not.toContain("run_subagent");
        const canonicalSkill = readFileSync(join(root, "skills", name, "SKILL.md"), "utf-8");
        expect(canonicalSkill).toContain("user-invocable: false");
        expect(canonicalSkill).toContain("run_subagent");
      }

      // Containment: zero symlinks anywhere inside target (separator-aware pathContains)
      const realTarget = realpathSync(target);
      const assertNoEscape = (dir: string): void => {
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
          const full = join(dir, entry.name);
          expect(lstatSync(full).isSymbolicLink()).toBe(false);
          expect(pathContains(realTarget, realpathSync(full))).toBe(true);
          if (entry.isDirectory()) assertNoEscape(full);
        }
      };
      assertNoEscape(target);

      // Mutation #1: tamper materialized go/SKILL.md -> STALE & CLI exit 1
      writeFileSync(join(target, "skills", "go", "SKILL.md"), "# tampered\n");
      expect(installProblems(target, root)).toContain("STALE: skills/go/SKILL.md");
      const staleCli = spawnSync("bun", [INSTALL_SCRIPT, "--target", target, "--plugin-root", root, "--check"], {
        encoding: "utf-8",
      });
      expect(staleCli.status).toBe(1);

      // EXTRA stray file detected & pruned on reinstall
      installVibeAdapter(target, root);
      const strayFile = join(target, "stray-extra.txt");
      writeFileSync(strayFile, "junk");
      expect(installProblems(target, root)).toContain("EXTRA: stray-extra.txt");
      installVibeAdapter(target, root);
      expect(existsSync(strayFile)).toBe(false);

      // Mutation #2: escaping symlink -> INVALID
      symlinkSync(join(outside, "escape.txt"), join(target, "escape-link.txt"));
      expect(installProblems(target, root).some((p) => p.startsWith("INVALID:"))).toBe(true);
      rmSync(join(target, "escape-link.txt"));

      // Mutation #4: add second canonical skill in source -> MISSING
      mkdirSync(join(root, "skills", "review"), { recursive: true });
      writeFileSync(join(root, "skills", "review", "SKILL.md"), "---\nname: review\ndescription: Review\n---\n# Review\n");
      expect(installProblems(target, root)).toContain("MISSING: skills/review/SKILL.md");
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(target, { recursive: true, force: true });
      rmSync(outside, { recursive: true, force: true });
    }
  });

  test("installer refuses symlinked target, overlapping source/target, non-Soleur non-empty target, self-install, and bad CLI flags", () => {
    const root = makeFixturePluginRoot([
      { rel: "engineering/cto.md", description: "Technical architecture advisor", body: "Act as CTO." },
    ]);
    const scratch = mkdtempSync(join(tmpdir(), "soleur-vibe-safety-"));
    try {
      expect(writeVibeAdapter(root)).toEqual([]);

      // Symlinked target refused
      const realDir = join(scratch, "real");
      mkdirSync(realDir, { recursive: true });
      const symTarget = join(scratch, "sym-target");
      symlinkSync(realDir, symTarget);
      expect(() => installVibeAdapter(symTarget, root)).toThrow(/symlinked/i);

      // Overlapping source/target refused
      expect(() => installVibeAdapter(root, root)).toThrow(/overlaps/i);

      // Non-empty non-Soleur dir refused
      const foreignDir = join(scratch, "foreign");
      mkdirSync(foreignDir, { recursive: true });
      writeFileSync(join(foreignDir, "important.txt"), "do not delete");
      expect(() => installVibeAdapter(foreignDir, root)).toThrow(/non-Soleur/i);
      expect(existsSync(join(foreignDir, "important.txt"))).toBe(true);

      // Installing from an already-materialized bundle refused
      const goodTarget = join(scratch, "good");
      installVibeAdapter(goodTarget, root);
      expect(() => installVibeAdapter(join(scratch, "copy2"), goodTarget)).toThrow(/already-materialized/i);

      // CLI --project + --target conflict and unknown flag exit 2
      const conflict = spawnSync("bun", [INSTALL_SCRIPT, "--project", "--target", goodTarget], { encoding: "utf-8" });
      expect(conflict.status).toBe(2);
      const unknown = spawnSync("bun", [INSTALL_SCRIPT, "--bogus"], { encoding: "utf-8" });
      expect(unknown.status).toBe(2);
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(scratch, { recursive: true, force: true });
    }
  });
});
