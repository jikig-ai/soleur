// Read the same discovery and approval state as /hooks. This client never
// starts a turn, writes config, or executes a hook.
import { execFile, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync, realpathSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const legacy = "soleur@soleur";
const skillsId = "soleur@soleur-codex";
const hooksId = "soleur-hooks@soleur-codex";
const manifest = "codex/expected-hooks.json";

export async function inspectCodex(cwd, timeoutMs = 45_000) {
  const server = spawn("codex", ["app-server"], { cwd, stdio: ["pipe", "pipe", "inherit"] });
  const lines = createInterface({ input: server.stdout });
  const replies = lines[Symbol.asyncIterator]();
  let failure;
  server.on("error", err => { failure = err; lines.close(); });
  server.stdin.on("error", err => { failure = err; lines.close(); });
  const timeout = setTimeout(() => {
    failure = new Error("Codex discovery timed out after " + timeoutMs / 1000 + " seconds");
    // A launcher and its child can share stdout. End the pending read
    // directly, then let the launcher forward SIGTERM in the cleanup below.
    lines.close();
    server.stdout.destroy();
  }, timeoutMs);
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
    if (server.exitCode === null && server.signalCode === null) {
      const force = setTimeout(() => server.kill("SIGKILL"), 1000);
      force.unref();
      server.once("exit", () => clearTimeout(force));
    }
  }
}

// Detect a partial refresh even when the previous companion is still trusted.
// Only Codex determines trust. This checksum is never put into Codex config.
export function runtimeDigest(root, exclude) {
  const hash = createHash("sha256");
  function visit(dir) {
    const entries = readdirSync(join(root, dir), { withFileTypes: true });
    for (const entry of entries.sort((a, b) => a.name < b.name ? -1 : 1)) {
      const path = join(dir, entry.name);
      if (path === exclude) continue;
      if (entry.isDirectory()) visit(path);
      else if (entry.isFile()) {
        hash.update(path).update("\0").update(createHash("sha256").update(readFileSync(join(root, path))).digest());
      } else throw new Error("Unexpected entry in Soleur package: " + path);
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
  const declarations = read(single ? "hooks/hooks.json" : manifest);
  if (!single && !/^[a-f0-9]{64}$/.test(declarations.digest)) throw new Error("Missing Soleur hooks checksum");
  const hooks = Object.entries(declarations.hooks).flatMap(([event, groups]) =>
    groups.flatMap(group => group.hooks.map(hook =>
      [event[0].toLowerCase() + event.slice(1), group.matcher ?? "", hook.command.split("/").pop().replace(/"$/, "")])));
  return { skills, hooks, digest: declarations.digest, skillsDigest: declarations.skillsDigest };
}

export function checkInstall(report, expected, mode = "split") {
  const single = mode === "legacy" || mode === "rollback";
  const active = [...report.skills, ...report.hooks].filter(item => item.enabled);
  if (report.errors.length) throw new Error("Codex reported discovery errors: " + JSON.stringify(report.errors));
  if (mode === "split" && active.some(item => item.pluginId === legacy)) {
    throw new Error("The legacy Soleur plugin is still active. Check the new pair with --check-migration.");
  }
  if (mode === "legacy" && active.some(item => [skillsId, hooksId].includes(item.pluginId))) {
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

function installedRoot(report, pluginId) {
  const active = report.skills.filter(skill => skill.enabled && skill.pluginId === pluginId);
  const entry = active.find(skill => skill.path?.endsWith("/codex/skills/go/SKILL.md"));
  if (!entry) throw new Error("Missing enabled go skill for " + pluginId);
  const root = resolve(dirname(entry.path), "../../..");
  if (active.some(skill => !skill.path || !resolve(skill.path).startsWith(root + "/"))) {
    throw new Error("Codex loaded Soleur skills from different installations.");
  }
  return root;
}

export function checkDeveloperInstall(report, source) {
  if (!report.skills.some(skill => skill.pluginId === skillsId && skill.enabled)) {
    return checkInstall(report, expectedInstall(source), "legacy");
  }
  // A published release can differ from a developer's working tree. Verify
  // the complete installed skills package, including files discovery omits.
  const root = installedRoot(report, skillsId);
  const expected = expectedInstall(root);
  if (!expected.digest || expected.skillsDigest !== runtimeDigest(root, manifest)) {
    throw new Error("Soleur skills differ from the installed release. Check codex-health.mjs --latest.");
  }
  return checkInstall(report, expected);
}

// An enabled, trusted installation can still be stale. Check both the Git
// checkout Codex manages and the copy it actually loads. Contact only the
// public distribution URL, never an origin supplied by the current project.
async function latestRevision(root) {
  const run = promisify(execFile);
  const { stdout } = await run("codex", ["plugin", "marketplace", "list", "--json"], { timeout: 20000 });
  const { marketplaces } = JSON.parse(stdout);
  const channel = marketplaces.find(item => item.name === "soleur-codex");
  if (channel?.marketplaceSource?.sourceType !== "git") throw new Error("Missing Git marketplace soleur-codex.");
  const ref = "refs/heads/codex-marketplace";
  // Project config, URL rewrites and replacement objects must not select
  // the authority for an upgrade. Only the public lookup needs the network.
  const git = async (...args) => (await run("git", args, {
    cwd: "/", timeout: 20000, env: {
      PATH: process.env.PATH, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null",
      GIT_NO_REPLACE_OBJECTS: "1", GIT_NO_LAZY_FETCH: "1", GIT_TERMINAL_PROMPT: "0",
      GIT_ALLOW_PROTOCOL: args[0] === "ls-remote" ? "https" : "",
    },
  })).stdout;
  const remote = await git("ls-remote", "--exit-code", "--heads", "https://github.com/jikig-ai/soleur.git", ref);
  const directory = join(channel.root, ".git");
  const revision = (await git("--git-dir", directory, "rev-parse", "HEAD")).trim();
  const stale = new Error("Soleur is out of date. Run codex plugin marketplace upgrade soleur-codex and check again.");
  if (!/^[0-9a-f]{40}$/.test(revision) || remote.trim() !== revision + "\t" + ref) throw stale;
  // Read the manifest from the commit, independent of both mutable copies.
  const published = await git("--git-dir", directory, "show", revision + ":plugins/soleur/" + manifest);
  if (readFileSync(join(root, manifest), "utf8") !== published ||
      runtimeDigest(root, manifest) !== JSON.parse(published).skillsDigest) throw stale;
  return revision;
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const flag = process.argv[2];
    if (process.argv.length > 3 || ![undefined, "--latest", "--check-migration", "--check-rollback"].includes(flag)) {
      throw new Error("Usage: codex-health.mjs [--latest | --check-migration | --check-rollback]");
    }
    const root = fileURLToPath(new URL("../", import.meta.url));
    const single = existsSync(join(root, "hooks/hooks.json"));
    if (single && flag) throw new Error("Run this check from the published skills package soleur@soleur-codex.");
    const report = await inspectCodex(process.cwd());
    const rollback = flag === "--check-rollback";
    if (!single && !rollback && realpathSync(installedRoot(report, skillsId)) !== realpathSync(root)) {
      throw new Error("Run the health check from the Soleur installation in the active Codex home.");
    }
    const target = rollback ? installedRoot(report, legacy) : root;
    const mode = rollback ? "rollback" : flag === "--check-migration" ? "migration" : single ? "legacy" : "split";
    const result = checkInstall(report, expectedInstall(target), mode);
    if (flag && !rollback) result.revision = await latestRevision(root);
    console.log(JSON.stringify(result));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
