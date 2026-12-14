// Read the same discovery and approval state as /hooks. This client never
// starts a turn, writes config, or executes a hook.
import { execFile, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync, realpathSync } from "node:fs";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const legacy = "soleur@soleur";
const skillsId = "soleur@soleur-codex";
const hooksId = "soleur-hooks@soleur-codex";

export async function inspectCodex(cwd) {
  const server = spawn("codex", ["app-server"], { cwd, stdio: ["pipe", "pipe", "inherit"] });
  const lines = createInterface({ input: server.stdout });
  const replies = lines[Symbol.asyncIterator]();
  let failure;
  server.on("error", err => { failure = err; lines.close(); });
  server.stdin.on("error", err => { failure = err; lines.close(); });
  const timeout = setTimeout(() => {
    failure = new Error("Codex discovery timed out after 45 seconds");
    server.kill("SIGKILL");
  }, 45000);
  async function request(id, method, params) {
    server.stdin.write(JSON.stringify({ id, method, params }) + "\n");
    for (;;) {
      const { done, value } = await replies.next();
      if (done) throw failure ?? new Error("Codex stopped during " + method);
      const reply = JSON.parse(value);
      if (reply.id !== id) continue;
      if (reply.error) throw new Error(reply.error.message);
      return reply.result;
    }
  }
  try {
    await request(1, "initialize", {
      clientInfo: { name: "soleur-smoke", version: "1.0.0" }, capabilities: { experimentalApi: true },
    });
    server.stdin.write(JSON.stringify({ method: "initialized" }) + "\n");
    const [skills] = (await request(2, "skills/list", { cwds: [cwd], forceReload: true })).data;
    const [hooks] = (await request(3, "hooks/list", { cwds: [cwd] })).data;
    const errors = [...hooks.errors, ...skills.errors.filter(e => JSON.stringify(e).includes("soleur"))];
    return { skills: skills.skills, hooks: hooks.hooks, errors };
  } finally {
    clearTimeout(timeout);
    lines.close();
    server.stdin.end();
    server.kill();
  }
}

// Detect a partial refresh even when the previous companion is still trusted.
// Only Codex determines trust. This checksum is never put into Codex config.
export function runtimeDigest(root) {
  const hash = createHash("sha256");
  function visit(dir) {
    const entries = readdirSync(join(root, dir), { withFileTypes: true });
    for (const entry of entries.sort((a, b) => a.name < b.name ? -1 : 1)) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) visit(path);
      else if (entry.isFile()) {
        hash.update(path).update("\0").update(createHash("sha256").update(readFileSync(join(root, path))).digest());
      } else throw new Error("Unexpected entry in Soleur hooks: " + path);
    }
  }
  visit("");
  return hash.digest("hex");
}

export function expectedInstall(root) {
  const read = path => JSON.parse(readFileSync(join(root, path), "utf8"));
  const skills = read(".codex-plugin/plugin.json").skills.flatMap(dir =>
    readdirSync(join(root, dir)).filter(name => existsSync(join(root, dir, name, "SKILL.md")))
      .map(name => "soleur:" + name));
  // Keep the expected registrations on the skills side too, so a partially
  // refreshed or missing companion cannot define its own expected hook set.
  const single = existsSync(join(root, "hooks/hooks.json"));
  const declarations = read(single ? "hooks/hooks.json" : "codex/expected-hooks.json");
  if (!single && !/^[a-f0-9]{64}$/.test(declarations.digest)) throw new Error("Missing Soleur hooks checksum");
  const hooks = Object.entries(declarations.hooks).flatMap(([event, groups]) =>
    groups.flatMap(group => group.hooks.map(hook =>
      [event[0].toLowerCase() + event.slice(1), group.matcher ?? "", hook.command.split("/").pop().replace(/"$/, "")])));
  return { skills, hooks, digest: declarations.digest };
}

export function checkInstall(report, expected, mode = "split") {
  const single = mode === "legacy";
  const active = [...report.skills, ...report.hooks].filter(item => item.enabled);
  if (report.errors.length) throw new Error("Codex reported discovery errors: " + JSON.stringify(report.errors));
  if (mode === "split" && active.some(item => item.pluginId === legacy)) {
    throw new Error("The legacy Soleur plugin is still active. Check the new pair with --check-migration.");
  }
  if (single && active.some(item => [skillsId, hooksId].includes(item.pluginId))) {
    throw new Error("Both Soleur installations are active. Finish the migration before using Soleur.");
  }
  const plugin = single ? legacy : skillsId;
  const skills = report.skills.filter(item => item.pluginId === plugin && item.enabled).map(item => item.name);
  const hooks = report.hooks.filter(item => item.pluginId === (single ? legacy : hooksId));
  const source = hooks[0]?.sourcePath;
  const names = hooks.map(h => {
    const file = h.command.split("/").pop().replace(/"$/, "");
    const path = join(dirname(source), file);
    if (h.sourcePath !== source || (h.command !== 'bash "' + path + '"' && !(single && h.command === path))) {
      throw new Error("Unexpected Soleur hook path. Check /hooks.");
    }
    return [h.eventName, h.matcher ?? "", file];
  });
  const sorted = items => JSON.stringify(items.map(item => JSON.stringify(item)).sort());
  const same = (a, b) => b.length > 0 && sorted(a) === sorted(b);
  if (!same(skills, expected.skills)) throw new Error("Missing, disabled, or unexpected skills in " + plugin);
  if (!same(names, expected.hooks) || (!single && report.hooks.some(h => h.pluginId === skillsId))) {
    throw new Error("Unexpected Soleur hook registrations. Check both installed packages in /hooks.");
  }
  const attention = hooks.filter(h => !h.enabled || h.trustStatus !== "trusted");
  if (attention.length) {
    const reasons = new Set(attention.map(h => !h.enabled ? "disabled" : h.trustStatus ?? "unknown"));
    throw new Error(attention.length + " Soleur hooks need attention (" + [...reasons].join(", ") +
      "). Review /hooks and start a new session before using Soleur.");
  }
  if (expected.digest && runtimeDigest(dirname(dirname(source))) !== expected.digest) {
    throw new Error("Soleur skills and hooks come from different releases. Run codex plugin marketplace upgrade soleur-codex.");
  }
  return { plugin, skills: skills.length, hooks: hooks.length, trusted: true };
}

// An enabled, trusted installation can still be stale. Check both the Git
// checkout Codex manages and the copy it actually loads. Contact only the
// public distribution URL, never an origin supplied by the current project.
async function latestRevision(root) {
  const run = async (command, ...args) => {
    const { stdout } = await promisify(execFile)(command, args, { timeout: 20000, encoding: "utf8" });
    return stdout.trim();
  };
  const { marketplaces } = JSON.parse(await run("codex", "plugin", "marketplace", "list", "--json"));
  const channel = marketplaces.find(item => item.name === "soleur-codex");
  if (channel?.marketplaceSource?.sourceType !== "git") throw new Error("Missing Git marketplace soleur-codex.");
  const ref = "refs/heads/codex-marketplace";
  const remote = await run("git", "ls-remote", "--exit-code", "--heads", "https://github.com/jikig-ai/soleur.git", ref);
  const revision = await run("git", "--git-dir", join(channel.root, ".git"), "rev-parse", "HEAD");
  if (!/^[0-9a-f]{40}$/.test(revision) || remote !== revision + "\t" + ref ||
      runtimeDigest(root) !== runtimeDigest(join(channel.root, "plugins/soleur"))) {
    throw new Error("Soleur is out of date. Run codex plugin marketplace upgrade soleur-codex and check again.");
  }
  return revision;
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const flag = process.argv[2];
    if (process.argv.length > 3 || ![undefined, "--latest", "--check-migration"].includes(flag)) {
      throw new Error("Usage: codex-health.mjs [--latest | --check-migration]");
    }
    const root = fileURLToPath(new URL("../", import.meta.url));
    const single = existsSync(join(root, "hooks/hooks.json"));
    if (single && flag) throw new Error("Run this check from the published skills package soleur@soleur-codex.");
    const report = await inspectCodex(process.cwd());
    const mode = flag === "--check-migration" ? "migration" : single ? "legacy" : "split";
    const result = checkInstall(report, expectedInstall(root), mode);
    if (flag === "--latest") result.revision = await latestRevision(root);
    console.log(JSON.stringify(result));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
