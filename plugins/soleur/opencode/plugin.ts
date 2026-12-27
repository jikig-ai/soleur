#!/usr/bin/env bun
/**
 * Soleur's OpenCode plugin — the OpenCode peer of `hooks/hooks.json`.
 *
 * LOAD SHAPE (measured — measurement §6.6 arm A). OpenCode 2.0.32 requires a **default**
 * export carrying an `id` and a `setup` function. The V1 named-export form
 * (`export const Soleur = async (ctx) => ({ hooks })`) is rejected outright:
 *   `Plugin must export a default definition with an id and an effect or setup function.`
 * A plain object importing `node:` builtins plus the host-provided `Tool` constructor is enough
 * to load (arms B/C). The only non-node import is `@opencode/plugin/effect`, supplied by the
 * host; no generator, agent-registry, schema-tool, or other package enters the import graph.
 *
 * WHY THIS FILE IS NOT GENERATED. It holds dispatch logic that has to be unit-tested by
 * import, and a generator-owned template string cannot be imported. The generator therefore
 * treats it as a **source file** (`ADAPTER_SOURCE_FILES` in `scripts/sync-opencode-adapter.ts`):
 * it asserts the file exists, never emits it, and never deletes it. The installer copies it
 * into `<configdir>/plugins/` with the `__SOLEUR_PLUGIN_ROOT__` token resolved.
 *
 * WHERE THE GUARDS BIND, AND WHY NOT SOMEWHERE ELSE (measurement §12). The Bash guards bind at
 * `ctx.permission.hook("evaluate")`, whose event carries the tool as `action` and the command
 * as `resources[0]`, with a **mutable** `effect: allow | ask | deny`. Measured live:
 *
 *   - `effect = "deny"` + `message` ⇒ the tool ends `{status:"error", error:{type:
 *     "permission.rejected", message}}`, it never runs, and the model reads the message.
 *   - `effect = "ask"` + `message` ⇒ the tool stays `running` awaiting a decision. A real
 *     prompt, so a guard's `ask` is delivered as an `ask` and NOT downgraded to a refusal.
 *
 * `ctx.tool.hook("execute.before")` has two independent branches. Top-level `execute` uses fresh
 * identity classification and throws the host's structured `Tool.Error` before execution; nested
 * tools keep their own hooks. A `shell` call remains **capture-only** (#10819): it publishes
 * `input.workdir` (the value the permission event does not carry) and non-empty `input.command`
 * (which OpenCode v2.6.x strips of leading `unset`/`export` prefixes in `permission.evaluate`'s
 * `resources`), and never throws into the real ask. A shell call with `workdir=$HOME` was judged
 * against the session directory, so `rm -rf *` was allowed that the destructive guard **denies**
 * in the directory the command asked for. The permission hook consumes that capture by call key,
 * verifies every non-empty `event.resources` entry is consistent with the captured command, and
 * passes the correlated `cwd` and command into the guard envelope.
 *
 * INVARIANTS. (1) One predicate, `decidesBash`, answers "is this a call the Bash guards see" — and
 * the envelope, the capture and the consume all ask it; a second copy of that question is how a
 * wire-name change reopens the hole at one site only. (2) The capture runs for every Bash call,
 * including one with no workdir, so a lookup miss means "the tool hook did not fire" rather than
 * "no workdir". (3) A capture is never deleted on consume, so a second evaluation of the same call
 * cannot fall back to the session directory. (4) A degraded correlation is announced; a captured
 * workdir that cannot be used escalates to `ask` instead of judging somewhere the operator did not
 * ask about.
 *
 * WHAT IT CANNOT DO (measurement §6.6). Every V2 hook surface communicates only by mutating
 * the event object it is handed, and `ctx.event.subscribe` is a one-way iterator with no
 * return channel. No hook can defer a stop, force a continuation, or veto a completion.
 * The completion marker is therefore observed, never enforced.
 */

import { spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { appendFileSync, closeSync, constants as fsConstants, existsSync, fstatSync, lstatSync, mkdirSync, openSync, readFileSync, readSync, readdirSync, realpathSync, renameSync, statSync, unlinkSync, writeSync } from "node:fs";
import { basename, dirname, join, relative, resolve } from "node:path";
import { Tool } from "@opencode/plugin/effect";

/** Replaced in place by `install-opencode-adapter.ts` with the checkout path. */
const INSTALLED_ROOT = "__SOLEUR_PLUGIN_ROOT__";

/**
 * Where the guard scripts live.
 *
 * In an installed copy the installer has already replaced `INSTALLED_ROOT` with the checkout
 * path, and this module sits at `<configdir>/plugins/`, so only the token knows where the
 * checkout is. In an unresolved copy — the committed tree, a test run — the module still sits
 * at `<checkout>/opencode/`, so its own parent IS the checkout. The two are told apart by the
 * plugin identity file (`.claude-plugin/plugin.json`), which only a checkout carries — the
 * repo's established root-resolution marker (devin/INSTRUCTIONS.md §Detection). (A module that
 * landed at `<configdir>/plugins/` still carrying the literal token must not resolve to a
 * *relative* token: a planted `__SOLEUR_PLUGIN_ROOT__/hooks/` directory inside the session's own
 * working directory would then supply both guard scripts. It is anchored at `/` so that path
 * cannot exist, and `decideBash` turns the failed spawn into a deny naming the dead path.) The
 * env override exists so a test or a local run can point at a checkout explicitly.
 */
function resolvePluginRoot(): string {
  const override = process.env["SOLEUR_OPENCODE_PLUGIN_ROOT"];
  if (override !== undefined && override !== "") return override;
  const sibling = resolve(import.meta.dir, "..");
  return existsSync(join(sibling, ".claude-plugin", "plugin.json")) ? sibling : join("/", INSTALLED_ROOT);
}

export const PLUGIN_ROOT = resolvePluginRoot();

/**
 * OpenCode tool wire name → the Claude Code tool name the guard scripts decide on.
 *
 * `shell` is the measured wire name of the shell tool on 2.0.32 (§12.1): a live
 * `tool.execute.before` carried `tool="shell"` and a live `permission.evaluate` carried
 * `action="shell"`. `bash` is kept as well because the permission-key table in the V1 docs
 * names the key `bash`; if the wire name ever tracks that table, the mapping still holds.
 * An unmapped name passes through unchanged, and the guards decline a name that is not `Bash`.
 */
const CLAUDE_TOOL_NAME: Readonly<Record<string, string>> = {
  shell: "Bash",
  bash: "Bash",
  edit: "Edit",
  write: "Write",
  read: "Read",
  grep: "Grep",
  glob: "Glob",
  apply_patch: "Write",
  skill: "Skill",
  webfetch: "WebFetch",
  websearch: "WebSearch",
  question: "AskUserQuestion",
  task: "Task",
  // The measured V2 spawn tool (§12.8): the same logical agent, named `subagent` on the wire.
  subagent: "Task",
};

/**
 * Shell guards are read fresh from the resolved `opencode/opencode.json` and validated against
 * canonical hooks before every classification. There is deliberately no hardcoded guard export.
 */

/**
 * Wall-clock bound for one guard spawn. In `hooks.json` the browser credential guard has no timeout field (the harness default
 * applies) and the destructive-command guard is registered at 30 s (#13614). 12 s is safe here because a timeout on this
 * adapter is not an allow: it denies with installer advice (`GUARD_RUN_FAILURE`), and the destructive-command guard stops
 * itself by 9 s. Its resend-once `bound-deadline` deny therefore does not apply to an OpenCode timeout (#13668).
 */
export type RuntimeAgentClass = "main" | "non-review" | "review" | "internal-non-review";

export interface RuntimeGuard {
  readonly id: string;
  readonly script: string;
}

export interface RuntimeClassification {
  readonly opencodeId: string;
  readonly canonicalId: string | null;
  readonly class: RuntimeAgentClass;
}

export interface RuntimeAuthority {
  readonly guards: readonly RuntimeGuard[];
  readonly classifications: ReadonlyMap<string, RuntimeClassification>;
}

/** Fresh, injectable authority input. The default reader is bounded and Node-only. */
export type AuthorityReader = (pluginRoot: string) => unknown;
export type RegistryReader = () => unknown;

export interface DecideOptions {
  readonly agent?: unknown;
  readonly authorityReader?: AuthorityReader;
  readonly registryReader?: RegistryReader;
}

const BUILT_IN_CLASSIFICATIONS: readonly RuntimeClassification[] = [
  { opencodeId: "build", canonicalId: null, class: "main" },
  { opencodeId: "plan", canonicalId: null, class: "main" },
  { opencodeId: "general", canonicalId: null, class: "non-review" },
  { opencodeId: "explore", canonicalId: null, class: "non-review" },
  { opencodeId: "compaction", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "title", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "summary", canonicalId: null, class: "internal-non-review" },
];

const MAX_AUTHORITY_BYTES = 4 * 1024 * 1024;
const MAX_AUTHORITY_AGENTS = 256;
const MAX_AUTHORITY_GUARDS = 32;
const MAX_AUTHORITY_SCRIPTS = 256;
const MAX_AUTHORITY_CLASSIFICATIONS = 512;

function authorityRecord(value: unknown, path: string): Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) throw new Error(`${path} must be an object`);
  return value as Record<string, unknown>;
}

function authorityArray(value: unknown, path: string, maximum: number): unknown[] {
  if (!Array.isArray(value) || value.length > maximum) throw new Error(`${path} must be an array of at most ${maximum}`);
  return value;
}

function authorityString(value: unknown, path: string): string {
  if (typeof value !== "string" || value === "") throw new Error(`${path} must be a non-empty string`);
  return value;
}

function authorityKeys(value: Record<string, unknown>, expected: readonly string[], path: string): void {
  const actual = Object.keys(value).sort();
  const wanted = [...expected].sort();
  if (actual.length !== wanted.length || actual.some((key, index) => key !== wanted[index])) {
    throw new Error(`${path} has missing or unknown fields`);
  }
}

function assertRealSubdir(root: string, name: string): string {
  const full = join(root, name);
  const stat = lstatSync(full);
  if (stat.isSymbolicLink() || !stat.isDirectory()) {
    throw new Error(`authority subdirectory is not a regular directory: ${name}`);
  }
  return full;
}

function readAuthorityJson(path: string): unknown {
  const fd = openSync(path, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_AUTHORITY_BYTES) {
      throw new Error(`authority file is not a bounded regular file: ${path}`);
    }
    const buffer = Buffer.allocUnsafe(stat.size + 1);
    let offset = 0;
    while (offset < buffer.length) {
      const bytesRead = readSync(fd, buffer, offset, buffer.length - offset, null);
      if (bytesRead === 0) break;
      offset += bytesRead;
    }
    if (offset === 0 || offset > MAX_AUTHORITY_BYTES) {
      throw new Error(`authority file is not a bounded regular file: ${path}`);
    }
    return JSON.parse(buffer.subarray(0, offset).toString("utf-8")) as unknown;
  } finally {
    closeSync(fd);
  }
}

function canonicalAgentPaths(root: string): string[] {
  const agentsRoot = assertRealSubdir(root, "agents");
  const found: string[] = [];
  const visit = (directory: string): void => {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      if (entry.isSymbolicLink()) throw new Error(`symbolic link in canonical agents: ${entry.name}`);
      const full = join(directory, entry.name);
      if (entry.isDirectory()) {
        visit(full);
        continue;
      }
      if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
      if (found.length >= MAX_AUTHORITY_AGENTS) throw new Error("too many canonical agents");
      found.push(`agents/${relative(agentsRoot, full).split("\\").join("/")}`);
    }
  };
  visit(agentsRoot);
  return found.sort();
}

function authorityScriptSizes(root: string): Record<string, number> {
  const hooksRoot = assertRealSubdir(root, "hooks");
  const sizes: Record<string, number> = {};
  const entries = readdirSync(hooksRoot, { withFileTypes: true });
  if (entries.length > MAX_AUTHORITY_SCRIPTS) throw new Error("too many hook directory entries");
  for (const entry of entries) {
    if (!entry.name.endsWith(".sh")) continue;
    if (entry.isSymbolicLink() || !entry.isFile()) throw new Error(`invalid guard script: ${entry.name}`);
    const fd = openSync(join(hooksRoot, entry.name), fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
    try {
      const stat = fstatSync(fd);
      if (!stat.isFile()) throw new Error(`invalid guard script: ${entry.name}`);
      sizes[`hooks/${entry.name}`] = stat.size;
    } finally {
      closeSync(fd);
    }
  }
  return sizes;
}

/** Read every authority input afresh; no setup-time snapshot is reused for a decision. */
export function readAuthoritySnapshot(pluginRoot: string): unknown {
  const opencodeDir = assertRealSubdir(pluginRoot, "opencode");
  const manifestDir = assertRealSubdir(pluginRoot, ".claude-plugin");
  const hooksDir = assertRealSubdir(pluginRoot, "hooks");
  return {
    document: readAuthorityJson(join(opencodeDir, "opencode.json")),
    agentPaths: canonicalAgentPaths(pluginRoot),
    manifest: readAuthorityJson(join(manifestDir, "agents.manifest.json")),
    hooks: readAuthorityJson(join(hooksDir, "hooks.json")),
    scriptSizes: authorityScriptSizes(pluginRoot),
  };
}

function parseRuntimeGuards(value: unknown): RuntimeGuard[] {
  const guards = authorityArray(value, "bashGuards", MAX_AUTHORITY_GUARDS).map((entry, index) => {
    const path = `bashGuards[${index}]`;
    const record = authorityRecord(entry, path);
    authorityKeys(record, ["id", "script"], path);
    const id = authorityString(record["id"], `${path}.id`);
    const script = authorityString(record["script"], `${path}.script`);
    if (!/^[a-z0-9-]+$/.test(id) || script !== `hooks/${id}.sh`) throw new Error(`${path} has an invalid guard tuple`);
    return { id, script };
  });
  if (new Set(guards.map((guard) => guard.id)).size !== guards.length) throw new Error("duplicate bashGuards id");
  return guards;
}

function parseRuntimeClassifications(value: unknown): RuntimeClassification[] {
  const classifications = authorityArray(value, "agentClassifications", MAX_AUTHORITY_CLASSIFICATIONS).map((entry, index) => {
    const path = `agentClassifications[${index}]`;
    const record = authorityRecord(entry, path);
    authorityKeys(record, ["opencodeId", "canonicalId", "class"], path);
    const opencodeId = authorityString(record["opencodeId"], `${path}.opencodeId`);
    if (opencodeId.length > 512 || opencodeId.includes(":") || opencodeId.includes("\\") || opencodeId.split("/").includes("..")) {
      throw new Error(`${path}.opencodeId is malformed`);
    }
    const canonicalId = record["canonicalId"];
    if (canonicalId !== null && (typeof canonicalId !== "string" || !canonicalId.startsWith("soleur:"))) {
      throw new Error(`${path}.canonicalId is malformed`);
    }
    const agentClass = authorityString(record["class"], `${path}.class`);
    if (agentClass !== "main" && agentClass !== "non-review" && agentClass !== "review" && agentClass !== "internal-non-review") {
      throw new Error(`${path}.class is unknown`);
    }
    if (agentClass === "review" && canonicalId === null) throw new Error(`${path} review scope has no canonical id`);
    return { opencodeId, canonicalId, class: agentClass };
  });
  if (new Set(classifications.map((entry) => entry.opencodeId)).size !== classifications.length) {
    throw new Error("duplicate agentClassifications id");
  }
  return classifications;
}

function parseRuntimeDocument(value: unknown): { guards: RuntimeGuard[]; classifications: RuntimeClassification[] } {
  const record = authorityRecord(value, "runtime document");
  authorityKeys(record, ["skills", "instructions", "bashGuards", "agentClassifications", "defaultPolicy"], "runtime document");
  for (const key of ["skills", "instructions"] as const) {
    const paths = authorityArray(record[key], key, 32);
    if (paths.length === 0) throw new Error(`${key} must not be empty`);
    paths.forEach((entry, index) => authorityString(entry, `${key}[${index}]`));
  }
  if (record["defaultPolicy"] !== "deny-unclassified") throw new Error("defaultPolicy must be deny-unclassified");
  return {
    guards: parseRuntimeGuards(record["bashGuards"]),
    classifications: parseRuntimeClassifications(record["agentClassifications"]),
  };
}

function classificationForPath(path: string): RuntimeClassification {
  if (!/^agents\/[A-Za-z0-9_.-]+(?:\/[A-Za-z0-9_.-]+)*\.md$/.test(path)) throw new Error(`invalid canonical agent path: ${path}`);
  const opencodeId = path.slice("agents/".length, -".md".length);
  const canonicalId = `soleur:${opencodeId.split("/").join(":")}`;
  const review = canonicalId.startsWith("soleur:engineering:review:") || canonicalId === "soleur:engineering:research:git-history-analyzer";
  return { opencodeId, canonicalId, class: review ? "review" : "non-review" };
}

function canonicalClassifications(value: unknown): RuntimeClassification[] {
  const paths = authorityArray(value, "agentPaths", MAX_AUTHORITY_AGENTS).map((entry, index) =>
    authorityString(entry, `agentPaths[${index}]`),
  );
  if (new Set(paths).size !== paths.length) throw new Error("duplicate canonical agent path");
  return paths.map(classificationForPath);
}

function manifestClassifications(value: unknown): RuntimeClassification[] {
  const record = authorityRecord(value, "manifest");
  authorityKeys(record, ["schemaVersion", "plugin", "count", "agents"], "manifest");
  if (record["schemaVersion"] !== 1 || record["plugin"] !== "soleur") throw new Error("manifest identity is not Soleur v1");
  const agents = authorityArray(record["agents"], "manifest.agents", MAX_AUTHORITY_AGENTS).map((entry, index) => {
    const path = `manifest.agents[${index}]`;
    const agent = authorityRecord(entry, path);
    authorityKeys(agent, ["id", "path", "name", "description", "model"], path);
    for (const key of ["id", "path", "name", "description", "model"] as const) authorityString(agent[key], `${path}.${key}`);
    const agentPath = authorityString(agent["path"], `${path}.path`);
    const classification = classificationForPath(agentPath);
    if (classification.canonicalId !== agent["id"]) throw new Error(`${path} id/path tuple mismatch`);
    return classification;
  });
  if (record["count"] !== agents.length) throw new Error("manifest count does not match its agents");
  return agents;
}

function matcherAdmitsBash(value: unknown): boolean {
  if (typeof value !== "string") return false;
  if (value === "" || value === "*") return true;
  if (/^[A-Za-z0-9_|]+$/.test(value)) return value.split("|").includes("Bash");
  try {
    return new RegExp(value).test("Bash");
  } catch {
    return false;
  }
}

function canonicalGuardTuples(value: unknown): RuntimeGuard[] {
  const document = authorityRecord(value, "hooks.json");
  const hooks = authorityRecord(document["hooks"], "hooks.json.hooks");
  const registrations = authorityArray(hooks["PreToolUse"], "hooks.json.PreToolUse", MAX_AUTHORITY_GUARDS * 2);
  const guards: RuntimeGuard[] = [];
  for (const [index, entry] of registrations.entries()) {
    const path = `PreToolUse[${index}]`;
    const registration = authorityRecord(entry, path);
    authorityKeys(registration, ["matcher", "hooks"], path);
    if (!matcherAdmitsBash(registration["matcher"])) continue;
    const commands = authorityArray(registration["hooks"], `${path}.hooks`, MAX_AUTHORITY_GUARDS);
    for (const [hookIndex, commandEntry] of commands.entries()) {
      const commandPath = `${path}.hooks[${hookIndex}]`;
      const command = authorityRecord(commandEntry, commandPath);
      const keys = Object.keys(command).sort();
      if (keys.some((key) => !["type", "command", "timeout"].includes(key)) || !keys.includes("type") || !keys.includes("command")) {
        throw new Error(`${commandPath} has missing or unknown fields`);
      }
      if (command["type"] !== "command") throw new Error(`${commandPath}.type must be command`);
      const text = authorityString(command["command"], `${commandPath}.command`);
      if (
        command["timeout"] !== undefined &&
        (typeof command["timeout"] !== "number" || !Number.isFinite(command["timeout"]) || command["timeout"] <= 0)
      ) {
        throw new Error(`${commandPath}.timeout is invalid`);
      }
      const match = text.match(/hooks\/([a-z0-9-]+)\.sh/);
      if (match === null) throw new Error(`${commandPath} has no guard script`);
      const id = match[1];
      if (id === "operator-stage-approval") continue;
      guards.push({ id, script: `hooks/${id}.sh` });
    }
  }
  if (guards.length === 0 || guards.length > MAX_AUTHORITY_GUARDS) throw new Error("invalid canonical guard count");
  if (new Set(guards.map((guard) => guard.id)).size !== guards.length) throw new Error("duplicate canonical guard id");
  return guards;
}

function sameJson(left: unknown, right: unknown): boolean {
  return JSON.stringify(left) === JSON.stringify(right);
}

/** Validate all authority inputs pairwise and return only exact, ordered classifications. */
export function validateAuthoritySnapshot(snapshot: unknown): RuntimeAuthority {
  const record = authorityRecord(snapshot, "authority snapshot");
  authorityKeys(record, ["document", "agentPaths", "manifest", "hooks", "scriptSizes"], "authority snapshot");
  const document = parseRuntimeDocument(record["document"]);
  const canonical = canonicalClassifications(record["agentPaths"]);
  const manifest = manifestClassifications(record["manifest"]);
  const byCanonicalId = (left: RuntimeClassification, right: RuntimeClassification): number =>
    (left.canonicalId ?? "").localeCompare(right.canonicalId ?? "");
  const byOpenCodeId = (left: RuntimeClassification, right: RuntimeClassification): number =>
    left.opencodeId.localeCompare(right.opencodeId);
  const canonicalSorted = [...canonical].sort(byCanonicalId);
  const manifestSorted = [...manifest].sort(byCanonicalId);
  if (!sameJson(canonicalSorted, manifestSorted)) throw new Error("canonical agent walk and manifest tuples differ");
  const expectedClassifications = [...BUILT_IN_CLASSIFICATIONS, ...canonical].sort(byOpenCodeId);
  if (!sameJson(document.classifications, expectedClassifications)) throw new Error("runtime classifications are stale or not exact");
  const guards = canonicalGuardTuples(record["hooks"]);
  if (!sameJson(document.guards, guards)) throw new Error("runtime guards differ from canonical order");
  const scriptSizes = authorityRecord(record["scriptSizes"], "scriptSizes");
  for (const guard of guards) {
    const size = scriptSizes[guard.script];
    if (typeof size !== "number" || !Number.isFinite(size) || size <= 0 || size > MAX_AUTHORITY_BYTES) {
      throw new Error(`guard script is missing or empty: ${guard.script}`);
    }
  }
  return {
    guards,
    classifications: new Map(expectedClassifications.map((entry) => [entry.opencodeId, entry])),
  };
}

const GUARD_TIMEOUT_MS = 12_000;

export interface ScriptRun {
  status: number | null;
  stdout: string;
  stderr: string;
  /**
   * The spawn error's code, when the process could not be started at all (`ENOENT`, `EACCES`,
   * `ENOTDIR`). `spawnSync` reports these as `status: null` with the reason only in `error`, so
   * discarding it makes an unenterable working directory indistinguishable from a moved checkout
   * and sends the operator to re-run an installer that will answer `ok`.
   */
  error?: string;
}

export type ScriptRunner = (script: string, stdin: string, cwd: string) => ScriptRun;

/** Run a hook script the way the harness does: JSON envelope in on stdin, JSON out on stdout. */
export function runScript(script: string, stdin: string, cwd: string): ScriptRun {
  const result = spawnSync("bash", [script], {
    input: stdin,
    cwd,
    encoding: "utf8",
    timeout: GUARD_TIMEOUT_MS,
    maxBuffer: 4 * 1024 * 1024,
    env: { ...process.env, CLAUDE_PROJECT_DIR: cwd },
  });
  return {
    status: result.status,
    stdout: typeof result.stdout === "string" ? result.stdout : "",
    stderr: typeof result.stderr === "string" ? result.stderr : "",
    ...(result.error === undefined ? {} : { error: result.error.code ?? result.error.message }),
  };
}

/** Last parseable JSON object in a stream — a script may print a diagnostic line first. */
function lastJsonObject(text: string): Record<string, unknown> | undefined {
  const whole = text.trim();
  if (whole !== "") {
    try {
      const parsed: unknown = JSON.parse(whole);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch {
      // fall through to the line scan
    }
  }
  const lines = text.split("\n");
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    const line = lines[i].trim();
    if (!line.startsWith("{")) continue;
    try {
      const parsed: unknown = JSON.parse(line);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch {
      // keep scanning
    }
  }
  return undefined;
}

function objectField(source: Record<string, unknown> | undefined, key: string): Record<string, unknown> | undefined {
  const value = source?.[key];
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}

export function claudeToolName(tool: string): string {
  return CLAUDE_TOOL_NAME[tool] ?? tool;
}

/**
 * Does a call with this wire name reach the Bash guards?
 *
 * One answer for three askers — the envelope constructor, the `execute.before` capture and the
 * `permission.evaluate` consume. Two copies of this question is the rot that would let the
 * measured wire name (`shell`) or its V1 spelling (`bash`) be handled at one site only, which is
 * silently the pre-fix behaviour: capture with no consume, or consume with no capture.
 */
export function decidesBash(tool: string): boolean {
  return claudeToolName(tool) === "Bash";
}

/**
 * The Claude PreToolUse envelope the guards parse. Returns `undefined` for any tool the guards
 * cannot decide, so no process is spawned for a call no guard would look at. `tool_input` is
 * passed through whole rather than pre-extracted: the destructive guard's documented behavior
 * on an absent or non-string `command` is to **ask**, and pre-extracting here would silently
 * turn that ask into an allow.
 */
export function guardEnvelope(
  tool: string,
  input: unknown,
  cwd: string,
  options: { readonly agentType?: string } = {},
): string | undefined {
  if (!decidesBash(tool)) return undefined;
  const name = claudeToolName(tool);
  const toolInput = input !== null && typeof input === "object" && !Array.isArray(input) ? input : {};
  return JSON.stringify({
    hook_event_name: "PreToolUse",
    tool_name: name,
    tool_input: toolInput,
    cwd,
    ...(options.agentType === undefined ? {} : { agent_type: options.agentType }),
  });
}

/**
 * What a `tool.execute.before` event said about the directory its command will start in.
 *
 * `absent` and `unusable` are deliberately different: the first is the normal case (no `workdir`
 * was supplied, so the session directory is correct), the second means the operator asked for a
 * directory this plugin cannot vouch for — and judging in the session directory instead is exactly
 * the hole #10819 reports, one order of magnitude rarer.
 */
export type WorkdirCapture =
  | { readonly kind: "absent" }
  | { readonly kind: "usable"; readonly path: string }
  | { readonly kind: "unusable"; readonly raw: string };

/**
 * Resolve the `workdir` a tool call carries. Total by construction: it never throws and never
 * returns a path it has not confirmed is a directory.
 *
 * A relative value is resolved against `baseDir` (the session directory) — measured, not assumed:
 * with the session moved to a worktree while the OpenCode process kept its launch cwd in the bare
 * checkout, `workdir: "plugins/soleur"` ran in the worktree. `realpathSync` then yields the physical
 * directory the shell's `chdir` reaches, so `path.resolve`'s lexical answer for a symlinked or
 * `..`-containing value cannot disagree with where the command actually runs.
 */
export function resolveWorkdir(input: unknown, baseDir: string): WorkdirCapture {
  if (input === null || typeof input !== "object" || Array.isArray(input)) return { kind: "absent" };
  const raw = (input as Record<string, unknown>)["workdir"];
  if (raw === undefined || raw === null) return { kind: "absent" };
  // A present but non-string value is a *shape* violation, not "no workdir was given": treating it
  // as absent would judge the call in the session directory without saying so, which is #10819's
  // silence one shape over. `null`/absent stay the normal case because a runtime may send either.
  if (typeof raw !== "string") return { kind: "unusable", raw: clip(String(raw)) };
  if (raw === "") return { kind: "absent" };
  try {
    // `resolve` already returns an absolute argument unchanged, and `statSync` throws for a missing
    // path, so neither `isAbsolute` nor `existsSync` earns a branch here.
    const absolute = resolve(baseDir, raw);
    if (!statSync(absolute).isDirectory()) return { kind: "unusable", raw: clip(raw) };
    return { kind: "usable", path: realpathSync(absolute) };
  } catch {
    return { kind: "unusable", raw: clip(raw) };
  }
}

/**
 * Clip wire-controlled text to a length an operator can read, after stripping what would forge a
 * record: `field()` removes the control characters, and the bound removes a megabyte of it.
 */
export function clip(value: string, max = 160): string {
  const flat = controlFree(value);
  return flat.length > max ? `${flat.slice(0, max)}…` : flat;
}

export interface GuardDecision {
  guard: string;
  decision: "deny" | "ask";
  reason: string;
}

/** Read `hookSpecificOutput.permissionDecision` out of a guard's stdout. No decision → undefined. */
export function parseGuardOutput(stdout: string): { decision: "deny" | "ask"; reason: string } | undefined {
  const specific = objectField(lastJsonObject(stdout), "hookSpecificOutput");
  const decision = specific?.["permissionDecision"];
  if (decision !== "deny" && decision !== "ask") return undefined;
  const reason = specific?.["permissionDecisionReason"];
  return { decision, reason: typeof reason === "string" ? reason : "" };
}

/** The guard id a failed guard *run* is reported under — never a guard that examined and declined. */
export const GUARD_RUN_FAILURE = "guard-did-not-run";
export const AUTHORITY_INVALID = "authority-invalid";
export const UNCLASSIFIED_AGENT = "unclassified-agent";

/**
 * Run one generated guard. `undefined` means it examined the call and declined.
 *
 * A run that did not produce a decision is not the same event. Guard scripts print a
 * decision or nothing and exit 0 in every path, so a non-zero status (missing or moved checkout,
 * an unresolved `__SOLEUR_PLUGIN_ROOT__` → 127, a spawn error, the 12 s timeout → `null`) means
 * the guard never spoke. That is a **deny**, with the dead path in the reason: the alternative is
 * a silent fail-open of the credential and destructive-command guards — a support failure dressed
 * as a feature, and the exact class this adapter's spec names as its load-bearing risk. Measured:
 * `decideBash("shell", {command:"rm -rf /"}, …)` returned `undefined` for a `{status:127}` runner
 * before this branch (10-seat review, 2026-10-19).
 */
function runGuard(guard: RuntimeGuard, envelope: string, cwd: string, runner: ScriptRunner, pluginRoot: string): GuardDecision | undefined {
  const script = join(pluginRoot, guard.script);
  const run = runner(script, envelope, cwd);
  const parsed = parseGuardOutput(run.stdout);
  if (parsed !== undefined) return { guard: guard.id, ...parsed };
  if (run.status === 0) return undefined;
  // A directory that cannot be entered and a guard that could not start share `status: null`, so
  // the error code decides which sentence the operator reads. Only a *directory* fault gets the
  // directory sentence: `ETIMEDOUT`/`ENOBUFS` are the guard's own limits, and `ENOENT` with an
  // existing cwd is a missing interpreter or script — telling that operator to create a
  // directory would send them to the wrong fix.
  if (run.error !== undefined && (run.error === "EACCES" || run.error === "ENOTDIR" || !existsSync(cwd))) {
    return {
      guard: GUARD_RUN_FAILURE,
      decision: "deny",
      reason: `the guard could not be started in \`${clip(cwd)}\` (${run.error}): ${script}. The working directory this call asked for is not enterable, so the command was NOT judged and NOT run. Create that directory and re-issue, or drop the \`workdir\` to be judged in the session directory.`,
    };
  }
  const how =
    run.status === null
      ? run.error === undefined
        ? "timed out or could not be spawned"
        : `could not be spawned (${run.error})`
      : `exited ${run.status}`;
  return {
    guard: GUARD_RUN_FAILURE,
    decision: "deny",
    reason: `the guard did not run (${how}): ${script}. The checkout the adapter points at may have moved or been removed — re-run \`bun "${INSTALLED_ROOT}/scripts/install-opencode-adapter.ts" --check\` from the plugin checkout. The command was NOT run, because an unrunnable guard cannot vouch for it.`,
  };
}

const MAX_REGISTRY_ENTRIES = 1024;
const MAX_REGISTRY_BYTES = 4 * 1024 * 1024;
const REGISTRY_TIMEOUT_MS = 3_000;
const REGISTRY_CLI_TIMEOUT_MS = 10_000;

/** Read the live registry via CLI fallback with hard process, output, and wall-clock bounds. */
export function readLiveRegistry(): unknown {
  const result = spawnSync("opencode", ["debug", "agents"], {
    encoding: "utf8",
    timeout: REGISTRY_CLI_TIMEOUT_MS,
    maxBuffer: MAX_REGISTRY_BYTES,
    env: process.env,
  });
  if (result.error !== undefined) throw new Error(`live registry read failed: ${result.error.message}`);
  if (result.status !== 0) throw new Error(`live registry exited ${String(result.status)}`);
  const stdout = typeof result.stdout === "string" ? result.stdout : "";
  if (Buffer.byteLength(stdout, "utf8") > MAX_REGISTRY_BYTES) throw new Error("live registry output exceeds its bound");
  return JSON.parse(stdout) as unknown;
}

/** Require exact live tuples for generated IDs; valid extra custom IDs remain unclassified. */
export function validateLiveRegistry(
  expected: ReadonlyMap<string, RuntimeClassification>,
  snapshot: unknown,
): void {
  const entries = authorityArray(snapshot, "live registry", MAX_REGISTRY_ENTRIES);
  const actual = new Map<string, { mode: string; hidden: boolean }>();
  for (const [index, value] of entries.entries()) {
    const path = `live registry[${index}]`;
    const record = authorityRecord(value, path);
    const id = authorityString(record["id"], `${path}.id`);
    const mode = authorityString(record["mode"], `${path}.mode`);
    if (mode !== "primary" && mode !== "subagent") throw new Error(`${path}.mode is invalid`);
    const hidden = record["hidden"];
    if (typeof hidden !== "boolean") throw new Error(`${path}.hidden must be boolean`);
    if (actual.has(id)) throw new Error(`duplicate live registry id: ${id}`);
    actual.set(id, { mode, hidden });
  }
  for (const [id, classification] of expected) {
    const entry = actual.get(id);
    if (entry === undefined) throw new Error(`live registry is missing generated id: ${id}`);
    const mode = classification.class === "main" || classification.class === "internal-non-review" ? "primary" : "subagent";
    const hidden = classification.class === "internal-non-review";
    if (entry.mode !== mode || entry.hidden !== hidden) throw new Error(`live registry mode/hidden mismatch: ${id}`);
  }
}

type FreshClassification =
  | { readonly kind: "verified"; readonly authority: RuntimeAuthority; readonly classification: RuntimeClassification }
  | { readonly kind: "denied"; readonly decision: GuardDecision };

function classifyFreshIdentity(pluginRoot: string, options: DecideOptions): FreshClassification {
  let authority: RuntimeAuthority;
  try {
    const reader = options.authorityReader ?? readAuthoritySnapshot;
    authority = validateAuthoritySnapshot(reader(pluginRoot));
    const registryReader = options.registryReader ?? readLiveRegistry;
    validateLiveRegistry(authority.classifications, registryReader());
  } catch (error) {
    return {
      kind: "denied",
      decision: {
        guard: AUTHORITY_INVALID,
        decision: "deny",
        reason: `authority validation failed: ${clip(String(error))}. Regenerate from a trusted canonical source, reinstall (\`bun "${INSTALLED_ROOT}/scripts/install-opencode-adapter.ts"\`), and restart OpenCode. The command was NOT run.`,
      },
    };
  }
  const classification =
    typeof options.agent === "string" && options.agent !== "" ? authority.classifications.get(options.agent) : undefined;
  if (classification === undefined) {
    return {
      kind: "denied",
      decision: {
        guard: UNCLASSIFIED_AGENT,
        decision: "deny",
        reason:
          "the OpenCode agent identity is missing, malformed, or absent from fresh authority tuples (use a canonical or reviewed built-in agent, or regenerate and reinstall after registering a canonical agent). The command was NOT run.",
      },
    };
  }
  return { kind: "verified", authority, classification };
}

/**
 * Validate fresh authority and classify the exact OpenCode identity before running any guard.
 * Verified main/non-review calls retain first-decision-wins. Exact review calls carry canonical
 * agent_type, evaluate every guard, and aggregate deny > ask > allow in canonical order.
 */
export function decideBash(
  tool: string,
  input: unknown,
  cwd: string,
  runner: ScriptRunner = runScript,
  pluginRoot: string = PLUGIN_ROOT,
  options: DecideOptions = {},
): GuardDecision | undefined {
  if (!decidesBash(tool)) return undefined;
  const classified = classifyFreshIdentity(pluginRoot, options);
  if (classified.kind === "denied") return classified.decision;
  const { authority, classification } = classified;
  const review = classification.class === "review";
  const envelope = guardEnvelope(
    tool,
    input,
    cwd,
    review && classification.canonicalId !== null ? { agentType: classification.canonicalId } : {},
  );
  if (envelope === undefined) return undefined;
  let selected: GuardDecision | undefined;
  for (const guard of authority.guards) {
    const decision = runGuard(guard, envelope, cwd, runner, pluginRoot);
    if (!review && decision !== undefined) return decision;
    if (!review || decision === undefined) continue;
    if (decision.decision === "deny") {
      if (selected?.decision !== "deny") selected = decision;
    } else if (selected === undefined) {
      selected = decision;
    }
  }
  return selected;
}

/**
 * The command a `permission.evaluate` event describes.
 *
 * Measured shape (§12.2): a shell call arrives as `action: "shell"`,
 * `resources: ["echo hello-from-probe"]` — one string that IS the command. Joining rather than
 * indexing is deliberate: it cannot lose text if a shell call ever arrives with more than one
 * resource, and it is identical to indexing on the measured shape.
 */
export function permissionCommand(resources: readonly unknown[]): string {
  return resources.filter((resource): resource is string => typeof resource === "string").join("\n");
}

/**
 * Decide a `permission.evaluate` event. Non-shell actions cost nothing: the tool-name gate
 * inside `guardEnvelope` returns before any process is spawned.
 */
export function decidePermission(
  action: unknown,
  resources: readonly unknown[],
  cwd: string,
  runner: ScriptRunner = runScript,
  pluginRoot: string = PLUGIN_ROOT,
  options: DecideOptions = {},
): GuardDecision | undefined {
  if (typeof action !== "string") return undefined;
  return decideBash(action, { command: permissionCommand(resources) }, cwd, runner, pluginRoot, options);
}

/**
 * The message the decision carries. The guard's own reason is already the operator-facing text
 * (`This command was NOT run. …` / `Stop and tell the person …`), so it is passed through whole
 * and only prefixed with which guard spoke — never rewritten, because the reason contains the
 * escalation instructions a person needs.
 */
export function decisionMessage(decision: GuardDecision): string {
  const head = `Soleur's ${decision.guard}:`;
  return decision.reason === "" ? head : `${head} ${decision.reason}`;
}

/** ADR-094: the corpus's frontmatter is stripped before injection. */
export function stripFrontmatter(text: string): string {
  return text.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, "");
}

/** A regular file that is not a symlink — the rules loader's prompt-injection defense, kept. */
function isRealFile(path: string): boolean {
  try {
    return lstatSync(path).isFile();
  } catch {
    return false;
  }
}

function additionalContext(stdout: string): string | undefined {
  const value = objectField(lastJsonObject(stdout), "hookSpecificOutput")?.["additionalContext"];
  return typeof value === "string" && value !== "" ? value : undefined;
}

/**
 * The rule corpus for a session, reuse-first.
 *
 * Where the repository carries the canonical loader (`.claude/hooks/session-rules-loader.sh` —
 * ADR-151's frontmatter strip, over-strip guard, symlink rejection, manifest and stamps), it is
 * invoked with a SessionStart envelope and its `additionalContext` is used verbatim. Otherwise
 * the corpus is read directly, keeping the two properties that must never be missing: a symlink
 * is refused, and frontmatter is stripped. Everything the loader adds on top of that (the
 * manifest, the tmpfs alarm block, the SOC 2 session-context snapshot) is not reproduced, and
 * the disposition ledger says so.
 */
export function rulesInjection(cwd: string, runner: ScriptRunner = runScript): string | undefined {
  const loader = join(cwd, ".claude", "hooks", "session-rules-loader.sh");
  if (isRealFile(loader)) {
    const envelope = JSON.stringify({ hook_event_name: "SessionStart", source: "startup", cwd });
    const injected = additionalContext(runner(loader, envelope, cwd).stdout);
    if (injected !== undefined) return injected;
  }
  const corpus = join(cwd, "AGENTS.rules.md");
  if (isRealFile(corpus)) return stripFrontmatter(readFileSync(corpus, "utf8"));
  return undefined;
}

/**
 * The post-compaction re-read directive. `compaction-state.sh` cannot be reused: it counts
 * `compact_boundary` records in a Claude Code transcript, which this harness has no equivalent
 * of. The directive is reproduced; the window bookkeeping is not (disposition: `downgraded`).
 */
export function compactionDirective(): string {
  return [
    "[soleur] A checkpoint summary has replaced part of this conversation.",
    "Re-read the rule corpus (`AGENTS.rules.md`, or the copy injected at session start) before",
    "continuing: a summary compresses rule bodies, and a rule you cannot quote is a rule you",
    "cannot follow.",
  ].join(" ");
}

/** Optional observation target. Unset means the completion observer writes nothing. */
const EVENT_LOG = process.env["SOLEUR_OPENCODE_EVENT_LOG"];

/**
 * The default writer. A failed append is announced once and then shrugged off: an unwritable log
 * path (a parent directory that does not exist is the common shape of that mistake) must not make
 * `setup` reject, because a rejected setup leaves **no hook bound at all** — no guards, no capture,
 * nothing — to protect a diagnostic channel.
 */
const defaultWriter = (() => {
  let broken = false;
  return (line: string): void => {
    if (EVENT_LOG === undefined) return;
    try {
      appendFileSync(EVENT_LOG, `${line}\n`);
    } catch (error) {
      if (broken) return;
      broken = true;
      console.error(
        `[soleur] the event log \`${clip(String(EVENT_LOG))}\` is not writable (${clip(String(error))}); continuing without the durable record. The log's parent directory must exist.`,
      );
    }
  };
})();

export interface AdapterFreshnessResult {
  status: "clean" | "refreshed" | "failed";
  detail?: string;
}

/** Injected collaborator (tests) / default installer check (installed copy). */
export type AdapterFreshness = () => AdapterFreshnessResult;

function controlFree(value: string): string {
  return value.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, "_");
}

/**
 * Default adapter freshness check, run once per plugin load from the installed plugin
 * (`<configdir>/plugins/soleur-plugin.ts`, so `import.meta.dir`'s parent IS the config dir).
 * In the checkout source `import.meta.dir` is `.../opencode`, so it is a no-op there.
 * `configDirOverride` exists for tests.
 *
 * `--check` writes diagnostics (MISSING/STALE/EXTRA) to stderr and exits 1 on drift; any
 * non-zero status is drift or a refusal, never clean. The installer is idempotent and
 * refuses an unparseable `opencode.json` rather than replacing it, so a refusal is reported
 * verbatim and never escalated to `--force`.
 */
export function defaultAdapterFreshness(
  pluginRoot: string = PLUGIN_ROOT,
  configDirOverride?: string,
): AdapterFreshnessResult {
  const sibling = resolve(import.meta.dir, "..");
  const configDir =
    configDirOverride ??
    (basename(import.meta.dir) === "plugins" || existsSync(join(sibling, "opencode.json")) ? sibling : undefined);
  if (configDir === undefined) return { status: "clean" };
  const installer = join(pluginRoot, "scripts", "install-opencode-adapter.ts");
  const common = ["--target", configDir, "--plugin-root", pluginRoot];
  const timeout = 15_000;
  const check = spawnSync("bun", [installer, "--check", ...common], { encoding: "utf8", timeout });
  if (check.error !== undefined) {
    return { status: "failed", detail: `bun check failed: ${check.error.message}` };
  }
  if (check.status === 0) return { status: "clean" };
  if (check.status === null) return { status: "failed", detail: "bun check timed out or did not start" };
  const checkDetail = `${check.stderr ?? ""}\n${check.stdout ?? ""}`.trim();
  if (checkDetail.includes("reason=authority-unverified")) {
    return {
      status: "failed",
      detail: "authority-unverified: vendored enhanced coverage needs independent --authority-root or --expected-authority-digest proof; reinstall was not attempted",
    };
  }
  const install = spawnSync("bun", [installer, ...common], { encoding: "utf8", timeout });
  if (install.error !== undefined) {
    return { status: "failed", detail: `bun install failed: ${install.error.message}` };
  }
  if (install.status === null) return { status: "failed", detail: "bun install timed out or did not start" };
  if (install.status !== 0) {
    const detail = `${install.stderr ?? ""}\n${install.stdout ?? ""}`.trim();
    return { status: "failed", detail: detail === "" ? `installer exited ${install.status}` : detail };
  }
  return { status: "refreshed", detail: configDir };
}

export interface PermissionEvaluateEvent {
  readonly action?: unknown;
  readonly resources?: readonly unknown[];
  readonly agent?: unknown;
  /**
   * Where the decision came from. Measured (§12.2): a `shell` call carries
   * `{type: "tool", messageID, id}` and that `id` equals the `tool.execute.before` event's `id`,
   * which is the only channel through which the per-call `workdir` can reach this event.
   */
  readonly source?: { readonly type?: unknown; readonly id?: unknown; readonly messageID?: unknown };
  effect: "allow" | "ask" | "deny";
  message?: string;
}

/** A `tool.execute.before` event. Measured keys: `tool, sessionID, agent, messageID, id, input`. */
export interface ToolBeforeEvent {
  readonly tool?: unknown;
  readonly id?: unknown;
  readonly messageID?: unknown;
  readonly agent?: unknown;
  readonly input?: unknown;
}

export interface SetupContext {
  location?: { directory?: string };
  app?: { readonly version?: unknown };
  agent?: {
    list(): Promise<unknown> | unknown;
  };
  permission: {
    hook(
      name: "evaluate",
      handler: (event: PermissionEvaluateEvent) => Promise<void> | void,
    ): Promise<unknown>;
  };
  /**
   * The capture surface (#10819). Optional because a runtime that does not offer it must still
   * load; absence, and a registration the runtime rejects, are both announced at setup rather than
   * ignored, because every decision then silently reverts to the session directory.
   */
  tool?: {
    hook(
      name: "execute.before",
      handler: (event: ToolBeforeEvent) => Promise<void> | void,
    ): Promise<unknown>;
  };
  session: {
    hook(
      name: string,
      handler: (event: Record<string, unknown>) => Promise<void> | void,
      options?: { providerID?: string },
    ): Promise<unknown>;
  };
  event: { subscribe(options?: { signal?: AbortSignal }): AsyncIterable<{ type?: string; data?: unknown }> };
}

/** Session-scoped injection state: inject once, then again after a compaction. */
interface SessionState {
  injected: boolean;
  compacted: boolean;
}

/**
 * Cap on remembered sessions. A long-lived `opencode serve` sees one session per conversation and
 * no session-end event was measured to hook (§6.6), so the map is bounded here and the oldest
 * entry is evicted first — `Map` preserves insertion order, so this is a two-line LRU.
 */
const MAX_SESSIONS = 500;

/**
 * Cap on captured tool calls. One entry per Bash call, keyed by `(messageID, id)`; a long-lived
 * `opencode serve` never tells the plugin a call is finished, so the map is bounded here.
 *
 * Eviction is **silent**, unlike `remember`'s. A capture that is lost is announced where it could
 * change a verdict — at the decision, as `workdir-uncorrelated cause=no-capture` — so an eviction
 * notice would be a second report of the same fact, emitted for calls whose evaluation never
 * arrived at all (cancelled, auto-allowed by the ruleset). Loudness belongs at the decision.
 */
const MAX_CALLS = 500;

/**
 * The key a call is captured and consumed under.
 *
 * `id` alone was the obvious choice and the wrong one: the measured id (`call_00_s3uv…`) reads as a
 * per-message counter, and one plugin instance is shared by every session an `opencode serve`
 * process hosts. `messageID` is measured on both events, so the pair makes a colliding suffix
 * harmless. Both ids are **required**: defaulting a missing one to `""` would collapse the key back
 * to the bare counter and hand one call's workdir to another, so an absent id is uncorrelated
 * (loud, session directory) rather than correlated on half a key.
 */
function callKey(messageID: string, id: string): string {
  return `${messageID}\u0000${id}`;
}

export interface CreateSetupOptions {
  readonly authorityReader?: AuthorityReader;
  readonly registryReader?: RegistryReader;
}

/**
 * Deterministic runtime attestation path outside generator/installer-owned trees, shared with
 * `seat-guard-preflight.sh` when `SOLEUR_OPENCODE_TOOL_SURFACE_FILE` / `--tool-surface-file` is unset.
 */
export function defaultToolSurfacePath(pluginRoot: string): string | undefined {
  const xdgState = process.env["XDG_STATE_HOME"];
  const home = process.env["HOME"];
  const stateBase =
    xdgState !== undefined && xdgState !== ""
      ? xdgState
      : home !== undefined && home !== ""
        ? join(home, ".local", "state")
        : undefined;
  if (stateBase === undefined) return undefined;
  let physical: string;
  try {
    physical = realpathSync(pluginRoot);
  } catch {
    physical = resolve(pluginRoot);
  }
  const digest = createHash("sha256").update(physical, "utf-8").digest("hex").slice(0, 16);
  return join(stateBase, "soleur", `opencode-tool-surface-${digest}.json`);
}

function normalizeWhitespace(value: string): string {
  return value.trim().replace(/\s+/g, " ");
}

function resourcesMatchCapturedCommand(resources: readonly unknown[] | undefined, command: string): boolean {
  if (resources === undefined || resources.length === 0) return true;
  const normalizedCommand = normalizeWhitespace(command);
  if (normalizedCommand === "") return false;
  for (const resource of resources) {
    if (typeof resource !== "string") continue;
    const normalizedResource = normalizeWhitespace(resource);
    if (normalizedResource === "") continue;
    if (!normalizedCommand.includes(normalizedResource)) return false;
  }
  return true;
}

/**
 * Build `setup`. The hooks are returned bound to injected collaborators so the unit tests can
 * drive them with a fake context and a fake script runner.
 */
export function createSetup(
  runner: ScriptRunner = runScript,
  pluginRoot: string = PLUGIN_ROOT,
  write: (line: string) => void = defaultWriter,
  report: (line: string) => void = (line) => console.error(line),
  adapterFreshness: AdapterFreshness = () => defaultAdapterFreshness(pluginRoot),
  options: CreateSetupOptions = {},
): (ctx: SetupContext) => Promise<void> {
  const authorityReader = options.authorityReader ?? readAuthoritySnapshot;
  const registryReader = options.registryReader;
  const sessions = new Map<string, SessionState>();
  const calls = new Map<
    string,
    { readonly workdir: WorkdirCapture; readonly command?: string; readonly commandConflict?: boolean }
  >();
  let freshnessNotice: string | undefined;

  /** Wire-controlled text before it goes into a TSV line: no C0/C1, no line/paragraph separators. */
  const field = (value: unknown): string => controlFree(String(value));

  /** Announce a refresh failure on both channels; never throws into setup. */
  const announceRefreshFailed = (detail: string): void => {
    const sentence = `adapter-refresh-failed: ${clip(detail)} — refresh with \`bun "${INSTALLED_ROOT}/scripts/install-opencode-adapter.ts"\` (without --check), then restart OpenCode`;
    freshnessNotice = `[soleur] ${sentence}`;
    try {
      announce("adapter-refresh-failed", `reason=${field(detail)}`, sentence);
    } catch {
      // The diagnostic channel is best-effort; never let it block guard binding.
    }
  };

  /** Announce vendored unverified-authority status without prescribing a futile self-reinstall. */
  const announceAuthorityUnverified = (detail: string): void => {
    const sentence = `adapter-authority-unverified: ${clip(detail)} — ordinary non-review work remains available; for enhanced review coverage pass independent \`--authority-root\` or \`--expected-authority-digest\` to \`install-opencode-adapter.ts --check\` / \`seat-guard-preflight.sh\`, or reinstall from a trusted canonical source.`;
    freshnessNotice = `[soleur] ${sentence}`;
    try {
      announce("adapter-authority-unverified", `reason=${field(detail)}`, sentence);
    } catch {
      // The diagnostic channel is best-effort; never let it block guard binding.
    }
  };

  /**
   * Announce a degraded correlation on both channels. The log file is off by default
   * (`SOLEUR_OPENCODE_EVENT_LOG` unset), so a log-only claim of loudness is false in the default
   * configuration; stderr visibility in the TUI is not measured, so neither channel alone is
   * enough. The sentence is for the operator, the TSV token for the record.
   */
  const announce = (token: string, detail: string, sentence: string): void => {
    report(`[soleur] ${sentence}`);
    // `detail` is fielded here as well as at the call sites: this is the single line assembler, so a
    // future caller that passes a raw path cannot break the column count.
    write(`soleur-opencode\t${token}\t${field(detail)}`);
  };

  /** Record a capture, keeping the map bounded. Write-once keys: conflicting replays latch fail-closed. */
  const recordCall = (key: string, capture: { readonly workdir: WorkdirCapture; readonly command?: string }): void => {
    const existing = calls.get(key);
    if (existing !== undefined) {
      if (existing.command !== capture.command) {
        calls.set(key, { ...existing, commandConflict: true });
      }
      return;
    }
    calls.set(key, capture);
    while (calls.size > MAX_CALLS) {
      const oldest = calls.keys().next();
      if (oldest.done === true) break;
      calls.delete(oldest.value);
    }
  };

  /** Remember a session's state, keeping the map bounded and the most recent entry last. */
  const remember = (id: string, state: SessionState): void => {
    sessions.delete(id);
    sessions.set(id, state);
    while (sessions.size > MAX_SESSIONS) {
      const oldest = sessions.keys().next();
      if (oldest.done === true) break;
      sessions.delete(oldest.value);
    }
  };

  return async function setup(ctx: SetupContext): Promise<void> {
    const sessionCwd = ctx.location?.directory ?? process.cwd();

    // Steady-state adapter freshness check (issue #14189), once per plugin load and BEFORE
    // hooks bind. It never throws and never blocks guard binding: a missing `bun`, a refused
    // `opencode.json`, or a throwing collaborator is announced, and the guards still bind.
    try {
      const freshness = adapterFreshness();
      if (freshness?.status === "refreshed") {
        const sentence =
          "installed OpenCode adapter was stale and has been refreshed; restart OpenCode before spawning agents (a running server does not reload agent stubs), then verify with `opencode debug agents`";
        freshnessNotice = `[soleur] ${sentence}`;
        announce("adapter-refreshed", `config=${field(freshness.detail ?? "")}`, sentence);
      } else if (freshness?.status === "failed") {
        const detail = freshness.detail ?? "unknown";
        if (detail.startsWith("authority-unverified:")) {
          announceAuthorityUnverified(detail);
        } else {
          announceRefreshFailed(detail);
        }
      }
    } catch (error) {
      announceRefreshFailed(String(error));
    }

    /**
     * The one directory a `shell` decision is judged against, or the escalation to make instead.
     *
     * `ask` is returned only when a workdir **was** captured and cannot be used. Falling back to the
     * session directory there is defect #10819 applied to the one case where the operator
     * explicitly asked for a different directory — and `effect = "ask"` is a measured channel
     * (§12.2), so the plugin can say "I cannot check this" instead of guessing.
     */
    const decisionCwd = (
      event: PermissionEvaluateEvent,
    ):
      | { kind: "decide"; cwd: string; command?: string; commandConflict?: boolean }
      | { kind: "unusable"; raw: string; message: string; command?: string; commandConflict?: boolean } => {
      const source = event.source;
      const id = source?.id;
      const idText = typeof id === "string" && id !== "" ? field(id) : "absent";
      // `source.type` is checked as well as the ids: a rule or config source whose id happened to
      // collide with a call id would otherwise apply a stale workdir and log success. A missing
      // message id is uncorrelatable rather than defaulted — with `""` on both sides a per-message
      // counter would collide across concurrent messages and hand call A's workdir to call B.
      const cause =
        source?.type !== "tool"
          ? "source-not-tool"
          : typeof id !== "string" || id === ""
            ? "id-absent"
            : typeof source.messageID !== "string"
              ? "message-id-absent"
              : undefined;
      if (cause !== undefined) {
        announce(
          "workdir-uncorrelated",
          `id=${idText}\tcause=${cause}`,
          `a shell call's permission event does not carry the ids the capture is keyed by (${cause}), so any per-call workdir cannot be correlated — this command is judged against the session directory instead. If this repeats, the runtime changed the event shape; check the OpenCode version.`,
        );
        return { kind: "decide", cwd: sessionCwd };
      }
      const captured = calls.get(callKey(source.messageID as string, id as string));
      if (captured === undefined) {
        announce(
          "workdir-uncorrelated",
          `id=${idText}\tcause=no-capture`,
          `the tool hook recorded nothing for shell call ${idText}, so any workdir it carried is unknown — this command is judged against the session directory instead. The tool hook did not fire; check the OpenCode version, then re-run \`install-opencode-adapter.ts --check\`.`,
        );
        return { kind: "decide", cwd: sessionCwd };
      }
      const { workdir: capture, command, commandConflict } = captured;
      const commandMeta = {
        ...(command === undefined ? {} : { command }),
        ...(commandConflict === true ? { commandConflict: true } : {}),
      };
      if (capture.kind === "absent") return { kind: "decide", cwd: sessionCwd, ...commandMeta };
      if (capture.kind === "usable") {
        write(`soleur-opencode\tworkdir-correlated\tcwd=${field(capture.path)}`);
        return { kind: "decide", cwd: capture.path, ...commandMeta };
      }
      announce(
        "workdir-unusable",
        `cwd=${field(capture.raw)}`,
        `this shell call asked to run in \`${capture.raw}\`, which is not a directory this plugin can use. The guards were run against the session directory instead and declined, so the command is not checked against the directory it asked for.`,
      );
      return {
        kind: "unusable",
        raw: capture.raw,
        message: `Soleur: this shell call asked for \`${capture.raw}\`, which is not a usable directory, so it could not be checked against the directory it asked for — the guards ran against the session directory and declined. Re-issue it without \`workdir\` to be checked here, or create that directory first.`,
        ...commandMeta,
      };
    };

    /** Deliver a guard decision onto the event, never relaxing an arriving `deny` into an `ask`. */
    const applyDecision = (event: PermissionEvaluateEvent, decision: GuardDecision | undefined): void => {
      if (decision === undefined) return;
      // Only `allow` arrivals were measured (§12.2); relaxing an unmeasured deny is the
      // silent-enforcement-loss direction.
      if (event.effect === "deny" && decision.decision === "ask") return;
      event.effect = decision.decision;
      event.message = decisionMessage(decision);
      // A guard that could not run, invalid authority, or an unclassified agent is an
      // operator-visible fault, announced on both channels using closed tokens.
      if (
        decision.guard === GUARD_RUN_FAILURE ||
        decision.guard === AUTHORITY_INVALID ||
        decision.guard === UNCLASSIFIED_AGENT
      ) {
        const logToken = decision.guard === GUARD_RUN_FAILURE ? "guard-run-failure" : decision.guard;
        report(`[soleur] ${logToken}: ${decision.reason}`);
        write(`soleur-opencode\t${logToken}\teffect=deny\t${field(decision.reason)}`);
      }
    };

    const hostAgent = registryReader === undefined && typeof ctx.agent?.list === "function" ? ctx.agent : undefined;
    const syncRegistryReader: RegistryReader = registryReader ?? readLiveRegistry;

    /** Read the live agent registry in-process from OpenCode's host API with a hard wall-clock bound. */
    const resolveHostRegistryReader = async (
      agent: NonNullable<SetupContext["agent"]>,
    ): Promise<RegistryReader> => {
      let timer: ReturnType<typeof setTimeout> | undefined;
      try {
        const listed = await Promise.race([
          Promise.resolve().then(() => agent.list()),
          new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error("host agent.list timed out")), REGISTRY_TIMEOUT_MS);
          }),
        ]);
        const snapshot =
          Array.isArray(listed)
            ? listed
            : listed !== null && typeof listed === "object" && "data" in listed
              ? (listed as Record<string, unknown>)["data"]
              : listed;
        return () => snapshot;
      } catch (error) {
        return () => {
          throw error;
        };
      } finally {
        if (timer !== undefined) clearTimeout(timer);
      }
    };

    const handlePermissionEvaluate = (event: PermissionEvaluateEvent, activeRegistryReader: RegistryReader): void => {
      const action = event.action;
      // ONE predicate for both sides (#10819). A non-Bash action returns before the map is touched:
      // the measured `external_directory` event fires FIRST with the same call id, and consuming it
      // there would lose the workdir before the decision that needs it.
      if (typeof action !== "string" || !decidesBash(action)) return;
      const target = decisionCwd(event);
      if (
        target.commandConflict === true ||
        (target.command !== undefined && !resourcesMatchCapturedCommand(event.resources, target.command))
      ) {
        applyDecision(event, {
          guard: GUARD_RUN_FAILURE,
          decision: "deny",
          reason:
            "captured shell input.command conflicted with or diverged from permission.evaluate resources. The command was NOT run.",
        });
        return;
      }
      const resources = target.command !== undefined ? [target.command] : (event.resources ?? []);
      if (target.kind === "decide") {
        applyDecision(
          event,
          decidePermission(action, resources, target.cwd, runner, pluginRoot, {
            agent: event.agent,
            authorityReader,
            registryReader: activeRegistryReader,
          }),
        );
        return;
      }
      // A captured workdir that cannot be used does NOT skip the guards: their cwd-independent
      // classes (a home wipe, an infra destroy, a credential-bearing snapshot, a forced push to the
      // default branch) are the ones that must survive, and running them costs one prompt at most.
      // Only when they decline does the unresolvable directory become the decision — and an
      // arriving `deny` is still never relaxed into that prompt.
      applyDecision(
        event,
        decidePermission(action, resources, sessionCwd, runner, pluginRoot, {
          agent: event.agent,
          authorityReader,
          registryReader: activeRegistryReader,
        }),
      );
      if (event.effect !== "allow") return;
      event.effect = "ask";
      event.message = target.message;
    };

    if (hostAgent !== undefined) {
      await ctx.permission.hook("evaluate", async (event) => {
        if (typeof event.action !== "string" || !decidesBash(event.action)) return;
        handlePermissionEvaluate(event, await resolveHostRegistryReader(hostAgent));
      });
    } else {
      await ctx.permission.hook("evaluate", (event) => {
        handlePermissionEvaluate(event, syncRegistryReader);
      });
    }

    /**
     * Shell capture only (#10819): publish `input.workdir` and non-empty `input.command` for the
     * decision above. Bound **after** the decision surface, so a runtime that rejects this
     * registration cannot leave the guards unbound; wrapped, because optional chaining covers an
     * absent `tool` and not a rejecting `hook()`. Never decides, never throws — a throw here would
     * preempt the real ask behind it. Top-level execute refusal is deliberately outside this
     * containment in `executeBefore`.
     */
    const capture = (event: ToolBeforeEvent): void => {
      try {
        const tool = event.tool;
        if (typeof tool !== "string" || !decidesBash(tool)) return;
        const id = event.id;
        const hasId = typeof id === "string" && id !== "";
        if (!hasId || typeof event.messageID !== "string") {
          announce(
            "workdir-uncapturable",
            `id=${hasId ? field(id) : "absent"}\treason=${hasId ? "message-id-absent" : "id-absent"}`,
            "a shell call reached the tool hook without the ids its permission event is keyed by, so its workdir cannot be published — the decision that follows is judged against the session directory. Check the OpenCode version.",
          );
          return;
        }
        const rawCommand =
          event.input !== null && typeof event.input === "object" && !Array.isArray(event.input)
            ? (event.input as Record<string, unknown>)["command"]
            : undefined;
        recordCall(callKey(event.messageID, id), {
          workdir: resolveWorkdir(event.input, sessionCwd),
          ...(typeof rawCommand === "string" && rawCommand !== "" ? { command: rawCommand } : {}),
        });
      } catch (error) {
        // Containment for the "never throw" promise: with total helpers this is unreachable, and it
        // must stay that way rather than becoming the one path that preempts the real ask.
        announce(
          "workdir-capture-error",
          `reason=${field(String(error))}`,
          `the workdir capture failed (${clip(String(error))}); this shell call is judged against the session directory and the guards still run.`,
        );
      }
    };

    /** Top-level execute refusal is separate from Bash capture and never sends JavaScript to guards. */
    const enforceExecute = (event: ToolBeforeEvent, activeRegistryReader: RegistryReader): void => {
      const classified = classifyFreshIdentity(pluginRoot, {
        agent: event.agent,
        authorityReader,
        registryReader: activeRegistryReader,
      });
      if (classified.kind === "denied") {
        report(`[soleur] guard-run-failure: ${classified.decision.reason}`);
        write(`soleur-opencode\tguard-run-failure\ttool=execute\t${field(classified.decision.reason)}`);
        throw new Tool.Error({ message: `${GUARD_RUN_FAILURE}: ${classified.decision.reason}` });
      }
      if (classified.classification.class === "review") {
        const message = "RS-EXECUTE: top-level execute is refused for an exact review identity before execution.";
        report(`[soleur] review-seat-guard: ${message}`);
        write(`soleur-opencode\treview-seat-guard\ttool=execute\tcode=RS-EXECUTE`);
        throw new Tool.Error({ message });
      }
    };

    const executeBefore =
      hostAgent !== undefined
        ? async (event: ToolBeforeEvent): Promise<void> => {
            if (event.tool === "execute") {
              enforceExecute(event, await resolveHostRegistryReader(hostAgent));
              return;
            }
            capture(event);
          }
        : (event: ToolBeforeEvent): void => {
            if (event.tool === "execute") {
              enforceExecute(event, syncRegistryReader);
              return;
            }
            capture(event);
          };

    const writeToolSurfaceAttestation = (status: "supported" | "rejected" | "absent"): void => {
      const envTarget = process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
      const hasHostVersion = typeof ctx.app?.version === "string" && ctx.app.version.trim() !== "";
      const target =
        envTarget !== undefined && envTarget !== ""
          ? envTarget
          : hasHostVersion
            ? defaultToolSurfacePath(pluginRoot)
            : undefined;
      if (target === undefined || target === "") return;
      let tempPath: string | undefined;
      let created = false;
      try {
        const parentDir = dirname(target);
        mkdirSync(parentDir, { recursive: true, mode: 0o700 });
        const parentStat = lstatSync(parentDir);
        if (parentStat.isSymbolicLink() || !parentStat.isDirectory()) return;
        try {
          const targetStat = lstatSync(target);
          if (targetStat.isSymbolicLink() || !targetStat.isFile()) return;
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code !== "ENOENT") return;
        }
        const opencodeDir = assertRealSubdir(pluginRoot, "opencode");
        const configPath = join(opencodeDir, "opencode.json");
        const fd = openSync(configPath, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
        let configDigest: string;
        try {
          const stat = fstatSync(fd);
          if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_AUTHORITY_BYTES) return;
          const buffer = Buffer.allocUnsafe(stat.size + 1);
          let offset = 0;
          while (offset < buffer.length) {
            const bytesRead = readSync(fd, buffer, offset, buffer.length - offset, null);
            if (bytesRead === 0) break;
            offset += bytesRead;
          }
          if (offset === 0 || offset > MAX_AUTHORITY_BYTES) return;
          configDigest = createHash("sha256").update(buffer.subarray(0, offset)).digest("hex");
        } finally {
          closeSync(fd);
        }
        const hostVersion = hasHostVersion ? (ctx.app?.version as string).trim() : "unknown";
        const payload = Buffer.from(
          `${JSON.stringify({
            tool: "execute.before",
            status,
            attestation: "direct-host-registration",
            hostVersion,
            configDigest,
          })}\n`,
          "utf-8",
        );
        tempPath = `${target}.${process.pid}.${randomBytes(8).toString("hex")}.tmp`;
        const outFd = openSync(
          tempPath,
          fsConstants.O_WRONLY | fsConstants.O_CREAT | fsConstants.O_EXCL | fsConstants.O_NOFOLLOW,
          0o600,
        );
        created = true;
        try {
          let written = 0;
          while (written < payload.length) {
            written += writeSync(outFd, payload, written, payload.length - written);
          }
        } finally {
          closeSync(outFd);
        }
        renameSync(tempPath, target);
      } catch (error) {
        if (created && tempPath !== undefined) {
          try {
            unlinkSync(tempPath);
          } catch {
            // Best-effort cleanup of temp file we created.
          }
        }
        write(`soleur-opencode\ttool-surface-attestation-error\treason=${field(String(error))}`);
      }
    };

    const noToolSurface = (reason: string, status: "rejected" | "absent"): void => {
      writeToolSurfaceAttestation(status);
      announce(
        "no-tool-hook-surface",
        `workdir-unavailable\texecute-unenforced\treason=${field(reason)}`,
        `this runtime offers no usable \`tool.execute.before\` surface (${clip(reason)}), so a shell call's \`workdir\` cannot be captured and top-level execute cannot be classified or refused — shell commands are judged against the session directory. The permission guards remain bound, but enhanced review coverage is unsupported.`,
      );
    };

    if (ctx.tool === undefined) {
      noToolSurface("the surface is absent", "absent");
    } else {
      try {
        await ctx.tool.hook("execute.before", executeBefore);
        writeToolSurfaceAttestation("supported");
      } catch (error) {
        noToolSurface(String(error), "rejected");
      }
    }

    await ctx.session.hook("context", (event) => {
      const cwd = typeof event["cwd"] === "string" ? event["cwd"] : sessionCwd;
      const rawSessionID = event["sessionID"];
      const sessionID = typeof rawSessionID === "string" ? rawSessionID : undefined;
      // A missing or non-string id gets no shared bucket: one session's `injected` must never
      // silence another's. Such an event injects and is not memoized.
      const state =
        sessionID === undefined ? { injected: false, compacted: false } : (sessions.get(sessionID) ?? { injected: false, compacted: false });
      if (state.injected && !state.compacted) return;
      const system = event["system"];
      if (!Array.isArray(system)) {
        write(`soleur-opencode\tcontext\tno-system-array\tsession=${field(sessionID)}`);
        return;
      }
      if (freshnessNotice !== undefined) {
        system.push({ type: "text", text: freshnessNotice });
        freshnessNotice = undefined;
        write(`soleur-opencode\tcontext\tadapter-notice\tinjected\tsession=${field(sessionID)}`);
      }
      // The compaction hook's own `system` reaches only the summarization call, so the re-read
      // directive has to ride the next real request — which is this one (measurement §12.3).
      if (state.compacted) system.push({ type: "text", text: compactionDirective() });
      const rules = rulesInjection(cwd, runner);
      if (rules !== undefined) system.push({ type: "text", text: rules });
      // One line per injection decision: whether the corpus landed must be answerable from the
      // log, so a hook that stops firing — or a corpus that moved — is visible rather than
      // indistinguishable from working.
      const outcome = rules === undefined ? "no-corpus" : `injected:${rules.length}`;
      write(`soleur-opencode\tcontext\t${outcome}\tsession=${field(sessionID)}\tcwd=${field(cwd)}`);
      if (sessionID !== undefined) remember(sessionID, { injected: true, compacted: false });
    });

    await ctx.session.hook("compaction", (event) => {
      const rawSessionID = event["sessionID"];
      if (typeof rawSessionID !== "string") {
        write(`soleur-opencode\tcompaction\tunkeyed\treread-not-armed`);
        return;
      }
      const state = sessions.get(rawSessionID) ?? { injected: false, compacted: false };
      remember(rawSessionID, { ...state, compacted: true });
      write(`soleur-opencode\tcompaction\treread-armed\tsession=${field(rawSessionID)}`);
    });

    // Observation only, and it must stay that way: §6.6 measured no return channel, so an idle
    // signal can be noticed and acted on by nothing. Off unless SOLEUR_OPENCODE_EVENT_LOG names
    // a path.
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe()) {
          const type = typeof event?.type === "string" ? event.type : "unknown";
          if (type.startsWith("session.")) write(`soleur-opencode\t${field(type)}\tadvisory-completion-marker-not-enforceable`);
        }
      } catch (error) {
        write(`soleur-opencode\tevent-stream-error\t${field(String(error))}`);
      }
    })();
  };
}

/**
 * The module's default export — a static object, because the loader reads `id` and `setup` off
 * the default export directly.
 */
export default {
  id: "soleur",
  setup: createSetup(),
};
