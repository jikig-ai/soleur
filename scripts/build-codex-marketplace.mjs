// Build from a clean checkout into a new directory. Codex fingerprints every
// file in the plugin that owns a hook, including documentation and tests.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { chmodSync, copyFileSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { runtimeDigest } from "../plugins/soleur/scripts/codex-health.mjs";

const repo = fileURLToPath(new URL("../", import.meta.url));
const source = join(repo, "plugins/soleur");
if (process.argv.length !== 3) throw new Error("Usage: node scripts/build-codex-marketplace.mjs NEW_DIRECTORY");
const out = resolve(process.argv[2]);
mkdirSync(out);
const skills = join(out, "plugins/soleur");
const guards = join(out, "plugins/soleur-hooks");
const read = file => JSON.parse(readFileSync(file, "utf8"));
function write(file, value) {
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, JSON.stringify(value, null, 2) + "\n");
}

// Use tracked paths and Git modes. Local settings, caches and symlinks must
// never enter either package. Codex drops symlinks during installation.
const files = new Map();
const { stdout: index } = await promisify(execFile)("git", ["ls-files", "--stage", "-z"], { cwd: source, encoding: "utf8" });
for (const record of index.split("\0")) {
  if (!record) continue;
  const meta = record.slice(0, record.indexOf("\t"));
  const path = record.slice(meta.length + 1);
  const [mode, , stage] = meta.split(" ");
  if (stage !== "0") throw new Error("Unmerged plugin path " + path);
  if (mode === "120000") continue;
  if (mode !== "100755" && mode !== "100644") throw new Error("Unexpected mode for " + path);
  files.set(path, mode === "100755" ? 0o755 : 0o644);
}
function copy(root, path) {
  const input = join(source, path);
  const output = join(root, path);
  if (!files.has(path) || !lstatSync(input).isFile()) throw new Error("Missing plugin file " + path);
  mkdirSync(dirname(output), { recursive: true });
  copyFileSync(input, output);
  chmodSync(output, files.get(path));
}

// Keep the canonical skill namespace, agent definitions and MCP bindings.
// In particular, never ship the implicit hooks/hooks.json in this package.
for (const path of files.keys()) {
  if (!path.startsWith("hooks/")) copy(skills, path);
}

// Executable dependencies and injected instructions belong to the approved
// package. A hook must never source code from the independently updated skills.
const runtime = new Set([
  "LICENSE", "NOTICE", "licenses/Apache-2.0.txt",
  "hooks/lib/hook-tool-kind.sh", "hooks/lib/shell-argv.pl",
  "codex/INSTRUCTIONS.md", "devin/INSTRUCTIONS.md",
  "scripts/resolve-git-root.sh", "scripts/pipeline-tally.sh", "scripts/plugin-version.sh",
  "scripts/lib/context-sanitize.sh", "scripts/lib/session-state.sh", "scripts/lib/operator-script.sh",
  "skills/session-retrospective-compound/scripts/triage-session.sh",
  "skills/agent-browser/scripts/redact-a11y-snapshot.py",
]);
const registrations = read(join(source, "hooks/hooks.json"));
for (const group of Object.values(registrations.hooks).flat()) {
  for (const hook of group.hooks) {
    const command = hook.command.replace(/^bash "([^"]+)"$/, "$1");
    const match = /^\$\{CLAUDE_PLUGIN_ROOT\}\/(hooks\/[\w-]+\.sh)$/.exec(command);
    if (hook.type !== "command" || !match) throw new Error("Review new hook dependencies before packaging " + hook.command);
    runtime.add(match[1]);
    // Codex substitutes the absolute path before launching the shell.
    hook.command = 'bash "${CLAUDE_PLUGIN_ROOT}/' + match[1] + '"';
  }
}
for (const path of runtime) copy(guards, path);
write(join(guards, "hooks/hooks.json"), registrations);
write(join(guards, ".codex-plugin/plugin.json"), {
  name: "soleur-hooks",
  description: "Soleur lifecycle hooks and command guards. Review them in /hooks before using Soleur.",
});
write(join(skills, "codex/expected-hooks.json"), { digest: runtimeDigest(guards), hooks: registrations.hooks });
const [canonical] = read(join(repo, ".agents/plugins/marketplace.json")).plugins;
write(join(out, ".agents/plugins/marketplace.json"), {
  name: "soleur-codex",
  interface: { displayName: "Soleur for Codex" },
  plugins: [canonical, {
    ...canonical, name: "soleur-hooks", source: { source: "local", path: "./plugins/soleur-hooks" },
  }],
});
