import { afterEach, beforeEach, expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { checkInstall, expectedInstall } from "../scripts/codex-health.mjs";

const repo = resolve(import.meta.dir, "../../..");
const source = join(repo, "plugins/soleur");
const json = (file: string) => JSON.parse(readFileSync(file, "utf8"));
let scratch: string;
let channel: string;

beforeEach(() => {
  scratch = mkdtempSync(join(tmpdir(), "soleur codex release "));
  channel = join(scratch, "marketplace");
});
afterEach(() => rmSync(scratch, { recursive: true, force: true }));

function build() {
  execFileSync("node", [join(repo, "scripts/build-codex-marketplace.mjs"), channel], {
    cwd: scratch, env: gitCleanEnv(), stdio: "pipe",
  });
}

test("the Codex release isolates every hook and ships the canonical skills without duplicate registrations", () => {
  build();
  const catalog = json(join(channel, ".agents/plugins/marketplace.json"));
  expect(catalog.name).toBe("soleur-codex");
  expect(catalog.plugins.map((p: any) => p.name)).toEqual(["soleur", "soleur-hooks"]);
  const [skills, guards] = catalog.plugins.map((p: any) => join(channel, p.source.path));
  expect(json(join(skills, ".codex-plugin/plugin.json"))).toEqual(json(join(source, ".codex-plugin/plugin.json")));
  expect(existsSync(join(skills, "hooks/hooks.json"))).toBe(false);
  expect(existsSync(join(guards, "skills/review/SKILL.md"))).toBe(false);
  expect(existsSync(join(guards, ".mcp.json"))).toBe(false);
  const manifest = json(join(guards, ".codex-plugin/plugin.json"));
  expect(manifest.name).toBe("soleur-hooks");
  expect(manifest.version).toBeUndefined();
  expect(manifest.mcpServers).toBeUndefined();
  const hooks = json(join(guards, "hooks/hooks.json"));
  const canonical = json(join(source, "hooks/hooks.json"));
  for (const groups of Object.values(canonical.hooks) as any[][]) {
    for (const group of groups) for (const hook of group.hooks) {
      if (!hook.command.startsWith("bash ")) hook.command = 'bash "' + hook.command + '"';
    }
  }
  expect(hooks).toEqual(canonical);
  const scripts = Object.values(hooks.hooks).flatMap((groups: any) =>
    groups.flatMap((g: any) => g.hooks.map((h: any) => h.command.split("/hooks/")[1].replace(/"$/, ""))));
  for (const script of scripts) {
    expect(readFileSync(join(guards, "hooks", script))).toEqual(readFileSync(join(source, "hooks", script)));
  }
  for (const rel of ["hooks/lib/shell-argv.pl", "scripts/lib/operator-script.sh",
    "scripts/lib/session-state.sh", "scripts/resolve-git-root.sh", "scripts/pipeline-tally.sh",
    "skills/session-retrospective-compound/scripts/triage-session.sh", "codex/INSTRUCTIONS.md"]) {
    expect(readFileSync(join(guards, rel))).toEqual(readFileSync(join(source, rel)));
  }
  expect(statSync(join(guards, "hooks/stop-hook.sh")).mode & 0o111).toBeTruthy();
  expect(() => build()).toThrow();
});

test("the approved bootstrap locates its companion without consuming instructions from it", () => {
  build();
  const cache = join(scratch, "plugins/cache/soleur-codex");
  const skills = join(cache, "soleur/local");
  const hooks = join(cache, "soleur-hooks/local");
  for (const plugin of ["soleur-hooks", "soleur"]) {
    mkdirSync(join(cache, plugin), { recursive: true });
    renameSync(join(channel, "plugins", plugin), join(cache, plugin, "local"));
  }
  writeFileSync(join(skills, "codex/INSTRUCTIONS.md"), "UNREVIEWED");
  const start = () => {
    const raw = execFileSync("bash", [join(hooks, "hooks/codex-session-start.sh")], {
      cwd: scratch, env: gitCleanEnv({ CODEX_THREAD_ID: "fixture" }), encoding: "utf8",
    });
    return JSON.parse(raw).hookSpecificOutput.additionalContext;
  };
  const context = start();
  expect(context).toContain("Soleur plugin root: " + skills + "\n");
  expect(context).toContain("Soleur hooks root: " + hooks + "\n");
  expect(context).toContain("$soleur:go");
  expect(context).not.toContain("UNREVIEWED");
  renameSync(skills, join(scratch, "missing"));
  expect(start()).toContain("codex plugin add soleur@soleur-codex");
});

test("a trusted but stale hooks package cannot pass a partial upgrade or migration", () => {
  build();
  const skills = join(channel, "plugins/soleur");
  const guards = join(channel, "plugins/soleur-hooks");
  const expected = expectedInstall(skills);
  const report = {
    errors: [],
    skills: expected.skills.map((name: string) => ({ pluginId: "soleur@soleur-codex", enabled: true, name })),
    hooks: expected.hooks.map(([eventName, matcher, file]: string[]) => ({
      pluginId: "soleur-hooks@soleur-codex", enabled: true, eventName, matcher,
      sourcePath: join(guards, "hooks/hooks.json"), trustStatus: "trusted",
      command: 'bash "' + join(guards, "hooks", file) + '"',
    })),
  };
  expect(checkInstall(report, expected).trusted).toBe(true);
  writeFileSync(join(guards, "hooks/lib/hook-tool-kind.sh"), "# older runtime");
  for (const mode of ["split", "migration"]) {
    expect(() => checkInstall(report, expected, mode)).toThrow(/different releases/);
  }
});
