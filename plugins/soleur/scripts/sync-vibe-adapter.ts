#!/usr/bin/env bun
/**
 * Generate the Mistral Vibe (Agent Plugins 1.0) adapter tree from the canonical Soleur tree.
 *
 *   bun plugins/soleur/scripts/sync-vibe-adapter.ts
 *   bun plugins/soleur/scripts/sync-vibe-adapter.ts --check
 *
 * Emits `plugins/soleur/vibe/plugin.json`, `plugins/soleur/vibe/ai.mistral.vibe/hooks.toml`,
 * and all 70 generated subagent TOML definitions under `plugins/soleur/vibe/ai.mistral.vibe/agents/`.
 * Zero skills are copied into git (ADR-245); `scripts/install-vibe-adapter.ts` materializes the
 * self-contained `~/.vibe/plugins/soleur/` bundle on the operator's machine.
 */

import {
  closeSync,
  constants as fsConstants,
  existsSync,
  fstatSync,
  lstatSync,
  mkdirSync,
  openSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { walkAgents, type CanonicalAgent } from "./sync-opencode-adapter";

/** Directory this generator owns, relative to the plugin root. */
export const ADAPTER_DIR = "vibe";

/** Hand-written source files inside `ADAPTER_DIR` (asserted present, never emitted or deleted). */
export const ADAPTER_SOURCE_FILES: readonly string[] = [
  `${ADAPTER_DIR}/INSTRUCTIONS.md`,
  `${ADAPTER_DIR}/vibe-hook-bridge.sh`,
];

/** Mistral Vibe v3.2.9 strict schema caps (vibe/core/plugins/_native.py). */
export const MAX_VIBE_AGENTS = 128;
export const MAX_VIBE_DESCRIPTION_CHARS = 300;
export const MAX_VIBE_DISPLAY_NAME_CHARS = 100;
export const MAX_VIBE_INSTRUCTIONS_CHARS = 65_536;
export const MAX_VIBE_AGENT_BYTES = 64 * 1024;
export const MAX_VIBE_HOOKS_BYTES = 64 * 1024;

const PLUGIN_ROOT = resolve(dirname(import.meta.filename), "..");

const READ_ONLY_SAFETY_PREFIXES = [
  "agents/engineering/research/",
  "agents/engineering/review/",
  "agents/engineering/discovery/",
] as const;

function isAdapterSource(relPath: string): boolean {
  return ADAPTER_SOURCE_FILES.includes(relPath);
}

function readRegularUtf8(path: string): string {
  const fd = openSync(path, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile()) throw new Error(`Refusing non-regular file: ${path}`);
    return readFileSync(fd, "utf-8");
  } finally {
    closeSync(fd);
  }
}

function stripFrontmatter(raw: string): string {
  const match = raw.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/);
  return (match ? raw.slice(match[0].length) : raw).trim();
}

/** Deterministically compact a canonical agent description to fit Vibe's 300-char schema cap. */
export function compactVibeDescription(raw: string): string {
  const normalized = raw.replace(/\s+/g, " ").trim();
  if (normalized.length === 0) return "Soleur specialist subagent.";
  if (normalized.length <= MAX_VIBE_DESCRIPTION_CHARS) return normalized;

  const limit = MAX_VIBE_DESCRIPTION_CHARS - 3;
  const candidate = normalized.slice(0, limit);
  const lastPeriod = candidate.lastIndexOf(". ");
  if (lastPeriod >= Math.floor(limit * 0.55)) {
    return `${candidate.slice(0, lastPeriod + 1).trimEnd()}`;
  }
  const lastSpace = candidate.lastIndexOf(" ");
  const cut = lastSpace >= Math.floor(limit * 0.6) ? candidate.slice(0, lastSpace) : candidate;
  return `${cut.replace(/[,;:\s]+$/, "")}...`;
}

/** Map `agents/engineering/review/security-sentinel.md` -> `engineering-review-security-sentinel`. */
export function vibeAgentStem(canonicalPath: string): string {
  return canonicalPath
    .replace(/^agents\//, "")
    .replace(/\.md$/, "")
    .replace(/\//g, "-")
    .toLowerCase();
}

/** Map canonical agent id `soleur:engineering:cto` -> Vibe subagent id `soleur:engineering-cto`. */
export function agentIdToVibeSubagent(agentId: string): string {
  const stripped = agentId.replace(/^soleur:/, "");
  return `soleur:${stripped.replace(/[:/]+/g, "-").toLowerCase()}`;
}

function displayNameFor(agent: CanonicalAgent): string {
  const leaf = agent.id.split(":").pop() ?? agent.id;
  const titled = leaf
    .split("-")
    .map((part) => (part.length <= 3 ? part.toUpperCase() : part[0].toUpperCase() + part.slice(1)))
    .join(" ");
  return titled.slice(0, MAX_VIBE_DISPLAY_NAME_CHARS);
}

function safetyFor(agent: CanonicalAgent): "safe" | "neutral" {
  return READ_ONLY_SAFETY_PREFIXES.some((prefix) => agent.path.startsWith(prefix)) ? "safe" : "neutral";
}

/** Escape a string as a TOML basic string ("..."). */
function tomlBasicString(value: string): string {
  const escaped = value
    .replace(/\\/g, "\\\\")
    .replace(/"/g, '\\"')
    .replace(/\u0008/g, "\\b")
    .replace(/\f/g, "\\f")
    .replace(/\n/g, "\\n")
    .replace(/\r/g, "\\r")
    .replace(/\t/g, "\\t")
    .replace(/[\u0000-\u0007\u000b\u000e-\u001f\u007f]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);
  return `"${escaped}"`;
}

function renderPluginManifest(): string {
  const manifest = {
    $schema: "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json",
    name: "soleur",
    description: "Company-as-a-Service agentic engineering plugin for Mistral Vibe.",
    author: { name: "Jikigai" },
    homepage: "https://soleur.ai",
    repository: "https://github.com/jikig-ai/soleur",
    license: "BSL-1.1",
    keywords: ["soleur", "agentic-engineering", "mistral-vibe", "skills", "subagents"],
    extensions: {
      "ai.mistral.vibe": {
        schemaVersion: 1,
        displayName: "Soleur",
        defaultEnabled: true,
      },
    },
  };
  return `${JSON.stringify(manifest, null, 2)}\n`;
}

function renderHooksToml(): string {
  const content = [
    "# Generated by plugins/soleur/scripts/sync-vibe-adapter.ts — do not edit by hand.",
    "# Canonical hook disposition ledger: .claude/hooks/vibe-dispositions.tsv (ADR-223).",
    "",
    "[[hooks]]",
    'name = "session-start"',
    'type = "session_start"',
    'command = "bash vibe-hook-bridge.sh session-start"',
    "timeout = 30.0",
    'description = "Load AGENTS.rules.md, check bare-root CWD, and verify Vibe adapter freshness"',
    "",
    "[[hooks]]",
    'name = "pre-tool-bash"',
    'type = "pre_tool"',
    'match = "re:bash|file_system\\\\.bash"',
    'command = "bash vibe-hook-bridge.sh pre-tool"',
    "timeout = 30.0",
    "strict = true",
    'description = "Enforce Soleur PreToolUse Bash safety guards fail-closed"',
    "",
  ].join("\n");

  if (Buffer.byteLength(content, "utf-8") > MAX_VIBE_HOOKS_BYTES) {
    throw new Error(`hooks.toml exceeds Vibe 64 KiB cap (${Buffer.byteLength(content, "utf-8")} bytes)`);
  }
  const parsed: unknown = Bun.TOML.parse(content);
  if (typeof parsed !== "object" || parsed === null || !Array.isArray((parsed as Record<string, unknown>).hooks)) {
    throw new Error("Generated hooks.toml failed TOML validation");
  }
  return content;
}

function renderAgentToml(root: string, agent: CanonicalAgent, inlineBody = false): string {
  const fullPath = join(root, agent.path);
  const body = stripFrontmatter(readRegularUtf8(fullPath));
  if (body.length > MAX_VIBE_INSTRUCTIONS_CHARS) {
    throw new Error(`Agent ${agent.id} body exceeds Vibe ${MAX_VIBE_INSTRUCTIONS_CHARS}-char cap (${body.length})`);
  }
  const description = compactVibeDescription(agent.description);
  const displayName = displayNameFor(agent);
  const safety = safetyFor(agent);

  const buildToml = (instructionsText: string): string =>
    [
      `# Generated from ${agent.path} by scripts/sync-vibe-adapter.ts — do not edit by hand.`,
      "schema_version = 1",
      'agent_type = "subagent"',
      `display_name = ${tomlBasicString(displayName)}`,
      `description = ${tomlBasicString(description)}`,
      `safety = ${tomlBasicString(safety)}`,
      'disabled_tools = ["task"]',
      `instructions = ${tomlBasicString(instructionsText)}`,
      "",
    ].join("\n");

  // Always validate the full inlined TOML against Vibe's 64 KiB byte cap and strict schema,
  // even when emitting thin pointer stubs for the committed git tree (avoids duplicating
  // canonical agent body text across git while guaranteeing materialized installs stay valid).
  const fullContent = buildToml(body);
  const byteLen = Buffer.byteLength(fullContent, "utf-8");
  if (byteLen > MAX_VIBE_AGENT_BYTES) {
    throw new Error(`Generated TOML for ${agent.id} exceeds Vibe ${MAX_VIBE_AGENT_BYTES}-byte cap (${byteLen} bytes)`);
  }

  const content = inlineBody
    ? fullContent
    : buildToml(
        `Soleur agent ${agent.id} (canonical definition: ${agent.path}). Run scripts/install-vibe-adapter.ts to materialize full inlined instructions for Mistral Vibe.`,
      );

  for (const candidate of inlineBody ? [fullContent] : [fullContent, content]) {
    const parsed: unknown = Bun.TOML.parse(candidate);
    if (typeof parsed !== "object" || parsed === null) {
      throw new Error(`Generated TOML for ${agent.id} failed parse`);
    }
    const record = parsed as Record<string, unknown>;
    if (
      record.schema_version !== 1 ||
      record.agent_type !== "subagent" ||
      typeof record.description !== "string" ||
      record.description.length === 0 ||
      record.description.length > MAX_VIBE_DESCRIPTION_CHARS ||
      record.active_model !== undefined
    ) {
      throw new Error(`Generated TOML for ${agent.id} failed strict Vibe schema validation`);
    }
  }
  return content;
}

/**
 * Compute the full map of generated files relative to `root` (e.g. `vibe/plugin.json`).
 * Committed git tree uses thin pointer stubs (`inlineBodies: false`) so canonical agent body
 * text is never duplicated in git; `install-vibe-adapter.ts` passes `inlineBodies: true` to
 * materialize full inlined instructions into `~/.vibe/plugins/soleur/`.
 */
export function expectedVibeAdapter(
  root: string = PLUGIN_ROOT,
  opts: { inlineBodies?: boolean } = {},
): Map<string, string> {
  const inlineBodies = opts.inlineBodies ?? false;
  const agents = walkAgents(root);
  if (agents.length === 0) {
    throw new Error(`No canonical agents found under ${join(root, "agents")}`);
  }
  if (agents.length > MAX_VIBE_AGENTS) {
    throw new Error(`Agent count ${agents.length} exceeds Vibe cap of ${MAX_VIBE_AGENTS}`);
  }

  const expected = new Map<string, string>();
  expected.set(`${ADAPTER_DIR}/plugin.json`, renderPluginManifest());
  expected.set(`${ADAPTER_DIR}/ai.mistral.vibe/hooks.toml`, renderHooksToml());

  const seenStems = new Set<string>();
  for (const agent of agents) {
    const stem = vibeAgentStem(agent.path);
    if (seenStems.has(stem)) {
      throw new Error(`Duplicate Vibe agent stem '${stem}' from ${agent.path}`);
    }
    seenStems.add(stem);
    expected.set(`${ADAPTER_DIR}/ai.mistral.vibe/agents/${stem}.toml`, renderAgentToml(root, agent, inlineBodies));
  }
  return expected;
}

function listExistingAdapterFiles(root: string): string[] {
  const base = join(root, ADAPTER_DIR);
  if (!existsSync(base)) return [];
  const found: string[] = [];
  const visit = (dir: string): void => {
    for (const entry of readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const full = join(dir, entry.name);
      if (entry.isSymbolicLink()) {
        found.push(`${ADAPTER_DIR}/${relative(base, full).split("\\").join("/")}`);
      } else if (entry.isDirectory()) {
        visit(full);
      } else if (entry.isFile()) {
        found.push(`${ADAPTER_DIR}/${relative(base, full).split("\\").join("/")}`);
      }
    }
  };
  visit(base);
  return found;
}

/** Return sorted list of DRIFT / MISSING / MISSING-SOURCE / EXTRA problems in `root/vibe`. */
export function vibeAdapterProblems(root: string = PLUGIN_ROOT): string[] {
  const expected = expectedVibeAdapter(root);
  const problems: string[] = [];

  for (const src of ADAPTER_SOURCE_FILES) {
    if (!existsSync(join(root, src))) {
      problems.push(`MISSING-SOURCE: ${src}`);
    }
  }

  for (const [relPath, want] of expected) {
    const full = join(root, relPath);
    if (!existsSync(full)) {
      problems.push(`MISSING: ${relPath}`);
      continue;
    }
    if (lstatSync(full).isSymbolicLink()) {
      problems.push(`INVALID: ${relPath} (symlink forbidden)`);
      continue;
    }
    const actual = readRegularUtf8(full);
    if (actual !== want) {
      problems.push(`DRIFT: ${relPath}`);
    }
  }

  for (const relPath of listExistingAdapterFiles(root)) {
    if (!isAdapterSource(relPath) && !expected.has(relPath)) {
      problems.push(`EXTRA: ${relPath}`);
    }
  }

  return problems.sort();
}

/** Write all generated files, prune stale generated extras, and return remaining problems. */
export function writeVibeAdapter(root: string = PLUGIN_ROOT): string[] {
  const expected = expectedVibeAdapter(root);
  for (const [relPath, content] of expected) {
    const full = join(root, relPath);
    mkdirSync(dirname(full), { recursive: true });
    writeFileSync(full, content, "utf-8");
  }
  for (const relPath of listExistingAdapterFiles(root)) {
    if (!isAdapterSource(relPath) && !expected.has(relPath)) {
      rmSync(join(root, relPath), { force: true });
    }
  }
  return vibeAdapterProblems(root);
}

const USAGE = `Usage: bun plugins/soleur/scripts/sync-vibe-adapter.ts [--root DIR] [--check] [--help]`;

function runCli(argv: readonly string[]): void {
  let root = PLUGIN_ROOT;
  let check = false;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      console.log(USAGE);
      process.exit(0);
    } else if (arg === "--check") {
      check = true;
    } else if (arg === "--root") {
      const next = argv[i + 1];
      if (!next || next.startsWith("-")) {
        console.error(`Error: --root requires a directory path\n${USAGE}`);
        process.exit(2);
      }
      root = resolve(next);
      i += 1;
    } else {
      console.error(`Error: unknown argument '${arg}'\n${USAGE}`);
      process.exit(2);
    }
  }

  const problems = check ? vibeAdapterProblems(root) : writeVibeAdapter(root);
  if (problems.length > 0) {
    for (const problem of problems) console.error(problem);
    process.exit(1);
  }
  console.log("vibe-adapter ok");
}

if (import.meta.main) {
  runCli(process.argv.slice(2));
}
