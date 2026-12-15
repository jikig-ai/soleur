import { afterEach, beforeEach, expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { checkDeveloperInstall, checkInstall, expectedInstall } from "../scripts/codex-health.mjs";
import marketplace from "../../../.agents/plugins/marketplace.json" with { type: "json" };
import registrations from "../hooks/hooks.json" with { type: "json" };
import metadata from "../.codex-plugin/plugin.json" with { type: "json" };

const repo = resolve(import.meta.dir, "../../..");
const source = join(repo, "plugins/soleur");
const json = (file: string): unknown => JSON.parse(readFileSync(file, "utf8"));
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
  const [plugin] = marketplace.plugins;
  expect(catalog).toEqual({
    name: "soleur-codex",
    interface: { displayName: "Soleur for Codex" },
    plugins: [plugin, { ...plugin, name: "soleur-hooks", source: { source: "local", path: "./plugins/soleur-hooks" } }],
  });
  const skills = join(channel, "plugins/soleur");
  const guards = join(channel, "plugins/soleur-hooks");
  expect(json(join(skills, ".codex-plugin/plugin.json"))).toEqual(metadata);
  const index = execFileSync("git", ["ls-files", "--stage", "-z", "--", ...metadata.skills], {
    cwd: source, env: gitCleanEnv(), encoding: "utf8",
  });
  const tracked = index.split("\0").filter(line => /^100(644|755) /.test(line))
    .map(line => line.slice(line.indexOf("\t") + 1))
    .filter(path => path.endsWith("/SKILL.md") && metadata.skills.some(dir => join(dir) === join(path, "../..")));
  const actualSkills = metadata.skills.flatMap(dir =>
    readdirSync(join(skills, dir)).map(name => join(dir, name, "SKILL.md"))
      .filter(path => existsSync(join(skills, path))));
  expect(actualSkills.sort()).toEqual(tracked.sort());
  expect(existsSync(join(skills, "hooks/hooks.json"))).toBe(false);
  expect(existsSync(join(guards, "skills/review/SKILL.md"))).toBe(false);
  expect(existsSync(join(guards, ".mcp.json"))).toBe(false);
  for (const rel of ["scripts/plugin-version.sh", "skills/agent-browser/scripts/redact-a11y-snapshot.py"]) {
    expect(existsSync(join(skills, rel))).toBe(true);
    expect(existsSync(join(guards, rel))).toBe(false);
  }
  expect(json(join(guards, ".codex-plugin/plugin.json"))).toEqual({
    name: "soleur-hooks",
    description: "Soleur lifecycle hooks and command guards. Review them in /hooks before using Soleur.",
  });
  // Pin the entire approval boundary. An extra generated file here could
  // silently tie a skills-only edit to another round of hook approvals.
  const files = new Set([
    "LICENSE", "NOTICE", "licenses/Apache-2.0.txt", "codex/INSTRUCTIONS.md", "devin/INSTRUCTIONS.md",
    "hooks/lib/hook-tool-kind.sh", "hooks/lib/shell-argv.pl", "scripts/lib/operator-script.sh",
    "scripts/lib/session-state.sh", "scripts/lib/context-sanitize.sh", "scripts/resolve-git-root.sh",
    "scripts/pipeline-tally.sh", "skills/session-retrospective-compound/scripts/triage-session.sh",
  ]);
  const canonical = structuredClone(registrations);
  for (const groups of Object.values(canonical.hooks)) {
    for (const group of groups) for (const hook of group.hooks) {
      if (!hook.command.startsWith("bash ")) hook.command = 'bash "' + hook.command + '"';
      files.add("hooks/" + hook.command.split("/hooks/")[1].replace(/"$/, ""));
    }
  }
  expect(json(join(guards, "hooks/hooks.json"))).toEqual(canonical);
  const actual = readdirSync(guards, { recursive: true }).filter(path => statSync(join(guards, path)).isFile());
  expect(actual.sort()).toEqual([...files, "hooks/hooks.json", ".codex-plugin/plugin.json"].sort());
  for (const rel of files) {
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
    skills: expected.skills.map((name: string) => ({
      pluginId: "soleur@soleur-codex", enabled: true, name,
      path: join(skills, "codex/skills", name.split(":")[1], "SKILL.md"),
    })),
    hooks: expected.hooks.map(([eventName, matcher, file]: string[]) => ({
      pluginId: "soleur-hooks@soleur-codex", enabled: true, eventName, matcher,
      sourcePath: join(guards, "hooks/hooks.json"), trustStatus: "trusted",
      command: 'bash "' + join(guards, "hooks", file) + '"',
    })),
  };
  expect(checkInstall(report, expected).trusted).toBe(true);
  expect(checkDeveloperInstall(report, source).trusted).toBe(true);
  const draft = join(scratch, "checkout");
  for (const dir of [".codex-plugin", "hooks", "skills/local-draft", "codex/skills"]) {
    mkdirSync(join(draft, dir), { recursive: true });
  }
  for (const file of [".codex-plugin/plugin.json", "hooks/hooks.json"]) {
    copyFileSync(join(source, file), join(draft, file));
  }
  writeFileSync(join(draft, "skills/local-draft/SKILL.md"), "# Local draft\n");
  expect(checkDeveloperInstall(report, draft).trusted).toBe(true);
  const mixed = report.skills.map((skill: { name: string; path: string }) => skill.name === "soleur:review"
    ? { ...skill, path: join(scratch, "other/skills/review/SKILL.md") } : skill);
  expect(() => checkDeveloperInstall({ ...report, skills: mixed }, source)).toThrow(/different installations/);
  writeFileSync(join(guards, "hooks/lib/hook-tool-kind.sh"), "# older runtime");
  expect(() => checkDeveloperInstall(report, source)).toThrow(/different releases/);
  for (const mode of ["split", "migration"]) {
    expect(() => checkInstall(report, expected, mode)).toThrow(/different releases/);
  }
  writeFileSync(join(skills, "skills/review/SKILL.md"), "# Interrupted refresh\n");
  expect(() => checkDeveloperInstall(report, draft)).toThrow(/differ from the installed release/);
});
