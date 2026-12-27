#!/usr/bin/env bun
/**
 * Materialize the Soleur Mistral Vibe (Agent Plugins 1.0) bundle into a Vibe plugins directory.
 *
 *   bun plugins/soleur/scripts/install-vibe-adapter.ts                 # ~/.vibe/plugins/soleur
 *   bun plugins/soleur/scripts/install-vibe-adapter.ts --project       # ./.vibe/plugins/soleur
 *   bun plugins/soleur/scripts/install-vibe-adapter.ts --target DIR
 *   bun plugins/soleur/scripts/install-vibe-adapter.ts --check [--target DIR | --project]
 *
 * Copies canonical PAYLOAD_DIRS + generated `vibe/` files as real files (zero escaping symlinks)
 * to satisfy Vibe's `_paths.py` containment check, emits Vibe-native `go`/`help`/`sync` entry shims
 * (`user-invocable: true`) without mutating canonical Claude Code SKILL.md files, and writes
 * `.soleur-vibe-source.json` recording checkout provenance for `--check` freshness checks.
 */

import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  realpathSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { readPayloadFile, walkPayloadFiles, type PayloadEntry } from "./install-opencode-adapter";
import { ADAPTER_DIR, expectedVibeAdapter } from "./sync-vibe-adapter";

const PLUGIN_ROOT = resolve(dirname(import.meta.filename), "..");

/** Provenance marker written into the materialized target so `--check` compares checkout -> target. */
export const VIBE_SOURCE_MARKER = ".soleur-vibe-source.json";

/** Canonical payload subtrees copied into the materialized Vibe plugin root. */
export const VIBE_PAYLOAD_DIRS = [
  "skills",
  "agents",
  "commands",
  "hooks",
  "scripts",
  "lib",
  ".claude-plugin",
] as const;

const VIBE_PAYLOAD_FILES = ["providers.lock.json"] as const;

const VIBE_ENTRY_SHIMS: Readonly<Record<"go" | "help" | "sync", { description: string; commandFile: string }>> = {
  go: {
    description: "Unified Soleur entry point that classifies intent and routes to the right workflow skill.",
    commandFile: "commands/go.md",
  },
  help: {
    description: "List all available Soleur commands, agents, and skills for Mistral Vibe.",
    commandFile: "commands/help.md",
  },
  sync: {
    description: "Analyze the codebase and populate the knowledge-base with conventions, patterns, and technical debt.",
    commandFile: "commands/sync.md",
  },
};

function renderVibeEntryShim(name: "go" | "help" | "sync"): string {
  const spec = VIBE_ENTRY_SHIMS[name];
  return [
    "---",
    `name: ${name}`,
    `description: "${spec.description}"`,
    "user-invocable: true",
    "---",
    "",
    `# /soleur:${name} (Mistral Vibe entry point)`,
    "",
    `You are the \`/soleur:${name}\` entry point for the Soleur plugin on **Mistral Vibe**.`,
    "",
    `The user's request is the text following \`/soleur:${name}\`. Treat it as \`$ARGUMENTS\`.`,
    "",
    `1. Read \`INSTRUCTIONS.md\` and \`${spec.commandFile}\` from this plugin root (\`~/.vibe/plugins/soleur/\` or \`.vibe/plugins/soleur/\`).`,
    `2. Follow every instruction in \`${spec.commandFile}\` using the Mistral Vibe tool and dispatch table in \`INSTRUCTIONS.md\`.`,
    "3. Invoke routed Soleur skills via the `skill` tool using `soleur:<skill>` (for example `soleur:brainstorm`, `soleur:plan`, `soleur:work`, `soleur:one-shot`).",
    "4. Spawn Soleur agents via the `task` tool using `soleur:<domain>-<name>` (for example `soleur:engineering-cto`). Subagents are depth-1 only.",
    "5. Do not improvise workflow steps when a registered route exists.",
    "",
  ].join("\n");
}

function sourceMarkerContent(pluginRoot: string): string {
  const canonicalRoot = existsSync(pluginRoot) ? realpathSync(pluginRoot) : resolve(pluginRoot);
  return `${JSON.stringify({ format: 1, kind: "soleur-vibe-install", sourceRoot: canonicalRoot }, null, 2)}\n`;
}

/** Build the complete expected file map inside the materialized Vibe target directory. */
export function expectedInstalledVibe(pluginRoot: string = PLUGIN_ROOT): Map<string, PayloadEntry> {
  const expected = new Map<string, PayloadEntry>();

  // 1. Canonical payload directories (real files, no symlinks).
  for (const dir of VIBE_PAYLOAD_DIRS) {
    for (const [relPath, entry] of walkPayloadFiles(pluginRoot, dir)) {
      expected.set(relPath, entry);
    }
  }
  for (const file of VIBE_PAYLOAD_FILES) {
    const entry = readPayloadFile(pluginRoot, file);
    if (entry) expected.set(file, entry);
  }

  // 2. Replace Devin shims for go/help/sync with Vibe-native user-invocable shims.
  for (const name of ["go", "help", "sync"] as const) {
    expected.set(`skills/${name}/SKILL.md`, {
      content: renderVibeEntryShim(name),
      executable: false,
    });
  }

  // 3. Generated Vibe adapter files (promoted to plugin root: plugin.json, ai.mistral.vibe/*).
  const generated = expectedVibeAdapter(pluginRoot);
  for (const [relPath, content] of generated) {
    const targetRel = relPath.replace(new RegExp(`^${ADAPTER_DIR}/`), "");
    expected.set(targetRel, { content, executable: false });
  }

  // 4. Hand-authored Vibe source files (INSTRUCTIONS.md, vibe-hook-bridge.sh).
  for (const [relPath, entry] of walkPayloadFiles(pluginRoot, ADAPTER_DIR)) {
    const targetRel = relPath.replace(new RegExp(`^${ADAPTER_DIR}/`), "");
    if (!expected.has(targetRel)) {
      expected.set(targetRel, entry);
    }
  }

  // 5. Provenance marker.
  expected.set(VIBE_SOURCE_MARKER, {
    content: sourceMarkerContent(pluginRoot),
    executable: false,
  });

  return expected;
}

function writeFileAtomic(destPath: string, entry: PayloadEntry): void {
  mkdirSync(dirname(destPath), { recursive: true });
  const tmpPath = `${destPath}.soleur-tmp-${process.pid}-${Date.now()}`;
  writeFileSync(tmpPath, entry.content, "utf-8");
  if (entry.executable) {
    chmodSync(tmpPath, 0o755);
  }
  renameSync(tmpPath, destPath);
}

function walkInstalledPaths(targetDir: string): { files: string[]; symlinks: string[] } {
  const files: string[] = [];
  const symlinks: string[] = [];
  if (!existsSync(targetDir)) return { files, symlinks };

  const visit = (dir: string): void => {
    for (const entry of readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const full = join(dir, entry.name);
      const rel = relative(targetDir, full).split("\\").join("/");
      const lst = lstatSync(full);
      if (lst.isSymbolicLink()) {
        symlinks.push(rel);
      } else if (lst.isDirectory()) {
        visit(full);
      } else if (lst.isFile()) {
        files.push(rel);
      }
    }
  };
  visit(targetDir);
  return { files, symlinks };
}

/** Check installed target against `pluginRoot` (zero writes). */
export function installProblems(targetDir: string, pluginRoot: string = PLUGIN_ROOT): string[] {
  const problems: string[] = [];
  const expected = expectedInstalledVibe(pluginRoot);

  if (!existsSync(targetDir)) {
    for (const relPath of [...expected.keys()].sort()) {
      problems.push(`MISSING: ${relPath}`);
    }
    return problems;
  }

  const realTarget = realpathSync(targetDir);
  const { files, symlinks } = walkInstalledPaths(targetDir);

  for (const sym of symlinks) {
    problems.push(`INVALID: ${sym} (symlinks forbidden inside Vibe plugin root)`);
  }

  const installedSet = new Set(files);
  for (const [relPath, want] of expected) {
    const full = join(targetDir, relPath);
    if (!installedSet.has(relPath)) {
      problems.push(`MISSING: ${relPath}`);
      continue;
    }
    const resolvedFull = realpathSync(full);
    if (!resolvedFull.startsWith(realTarget)) {
      problems.push(`INVALID: ${relPath} (resolves outside plugin root)`);
      continue;
    }
    const actual = readFileSync(full, "utf-8");
    if (actual !== want.content) {
      problems.push(`STALE: ${relPath}`);
    }
  }

  for (const relPath of files) {
    if (!expected.has(relPath)) {
      problems.push(`EXTRA: ${relPath}`);
    }
  }

  return problems.sort();
}

/** Materialize or refresh the Vibe plugin bundle in `targetDir`. */
export function installVibeAdapter(targetDir: string, pluginRoot: string = PLUGIN_ROOT): string[] {
  const expected = expectedInstalledVibe(pluginRoot);
  mkdirSync(targetDir, { recursive: true });

  const { files, symlinks } = walkInstalledPaths(targetDir);
  for (const sym of symlinks) {
    rmSync(join(targetDir, sym), { force: true });
  }
  for (const relPath of files) {
    if (!expected.has(relPath)) {
      rmSync(join(targetDir, relPath), { force: true });
    }
  }

  for (const [relPath, entry] of expected) {
    writeFileAtomic(join(targetDir, relPath), entry);
  }

  return installProblems(targetDir, pluginRoot);
}

function defaultUserTarget(): string {
  const vibeHome = process.env.VIBE_HOME?.trim() || join(homedir(), ".vibe");
  return join(vibeHome, "plugins", "soleur");
}

const USAGE = `Usage: bun plugins/soleur/scripts/install-vibe-adapter.ts [--target DIR | --project] [--plugin-root DIR] [--check] [--help]`;

function runCli(argv: readonly string[]): void {
  let target: string | undefined;
  let project = false;
  let pluginRoot = PLUGIN_ROOT;
  let check = false;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      console.log(USAGE);
      process.exit(0);
    } else if (arg === "--check") {
      check = true;
    } else if (arg === "--project") {
      project = true;
    } else if (arg === "--target") {
      const next = argv[i + 1];
      if (!next || next.startsWith("-")) {
        console.error(`Error: --target requires a directory path\n${USAGE}`);
        process.exit(2);
      }
      target = resolve(next);
      i += 1;
    } else if (arg === "--plugin-root") {
      const next = argv[i + 1];
      if (!next || next.startsWith("-")) {
        console.error(`Error: --plugin-root requires a directory path\n${USAGE}`);
        process.exit(2);
      }
      pluginRoot = resolve(next);
      i += 1;
    } else {
      console.error(`Error: unknown argument '${arg}'\n${USAGE}`);
      process.exit(2);
    }
  }

  if (project && target) {
    console.error(`Error: --project and --target are mutually exclusive\n${USAGE}`);
    process.exit(2);
  }

  const resolvedTarget = target ?? (project ? resolve(process.cwd(), ".vibe", "plugins", "soleur") : defaultUserTarget());
  const problems = check
    ? installProblems(resolvedTarget, pluginRoot)
    : installVibeAdapter(resolvedTarget, pluginRoot);

  if (problems.length > 0) {
    for (const problem of problems) console.error(problem);
    process.exit(1);
  }
  console.log("vibe-install ok");
}

if (import.meta.main) {
  runCli(process.argv.slice(2));
}
