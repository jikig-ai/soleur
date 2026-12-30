#!/usr/bin/env bun
/**
 * Generate the OpenCode adapter tree from the canonical tree.
 *
 *   bun plugins/soleur/scripts/sync-opencode-adapter.ts
 *   bun plugins/soleur/scripts/sync-opencode-adapter.ts --check
 *
 * OpenCode registers skills straight from the canonical tree through the `skills` config
 * key (measurement §2.0), so — unlike Cursor — **no skill tree is generated**. Only
 * agents and commands need a generated front door, because:
 *
 *   - agents are discovered from a path, register as `mode: primary` unless
 *     `mode: subagent` is emitted, and ignore frontmatter `name:` (§3.0). A primary
 *     agent is unreachable from the `subagent` tool, so the field is the whole gate.
 *   - commands register from `commands/<name>.md` by filename stem and take
 *     `$ARGUMENTS` (§4.0).
 *
 * `--check` prints nothing but `opencode-adapter ok` when the committed tree matches a
 * fresh walk; a drift, a missing stub, a stale extra, or a canonical agent with no stub
 * exits 1 and names the path. There is no second checker.
 *
 * **Paths naming this checkout are emitted as `__SOLEUR_PLUGIN_ROOT__`, never absolute.**
 * The tree is committed, so an absolute path would be wrong on every other machine and
 * would make `--check` machine-dependent. `scripts/install-opencode-adapter.ts`
 * resolves the token at install time.
 */

import { closeSync, constants as fsConstants, existsSync, fstatSync, mkdirSync, openSync, readdirSync, readFileSync, rmSync, writeFileSync } from "fs";
import { dirname, join, relative, resolve } from "path";
import { parse as parseYaml } from "yaml";
import { pathToAgentId } from "../lib/agent-registry";

/** Directory this generator owns, relative to the plugin root. */
export const ADAPTER_DIR = "opencode";

/** Stands in for the plugin checkout in every emitted path. Resolved by the installer. */
export const PLUGIN_ROOT_TOKEN = "__SOLEUR_PLUGIN_ROOT__";

/**
 * Hand-written files inside `ADAPTER_DIR`. The generator asserts each one EXISTS but never
 * emits it, never drift-checks its bytes and never deletes it.
 *
 * `opencode/plugin.ts` is the reason this set exists: it carries the hook dispatch logic, which
 * has to be unit-tested by import — and a template string in this file cannot be imported. So
 * the module is source, the generated stubs around it are not, and the drift check must be able
 * to tell them apart without losing the "a committed tree is present" guarantee.
 */
export const ADAPTER_SOURCE_FILES: readonly string[] = [`${ADAPTER_DIR}/plugin.ts`];

function isAdapterSource(path: string): boolean {
  return ADAPTER_SOURCE_FILES.includes(path);
}

const PLUGIN_ROOT = resolve(dirname(import.meta.filename), "..");

export interface CanonicalAgent {
  /** Repo-relative canonical path, e.g. `agents/engineering/cto.md`. */
  path: string;
  /** Canonical registry id, e.g. `soleur:engineering:cto`. */
  id: string;
  description: string;
}

export interface GuardTuple {
  id: string;
  script: string;
}

export type AgentClass = "main" | "non-review" | "review" | "internal-non-review";

export interface AgentClassification {
  opencodeId: string;
  canonicalId: string | null;
  class: AgentClass;
}

export interface ConfigFragment {
  skills: string[];
  instructions: string[];
  bashGuards: GuardTuple[];
  agentClassifications: AgentClassification[];
  defaultPolicy: "deny-unclassified";
}

const BUILT_IN_CLASSIFICATIONS: readonly AgentClassification[] = [
  { opencodeId: "build", canonicalId: null, class: "main" },
  { opencodeId: "plan", canonicalId: null, class: "main" },
  { opencodeId: "general", canonicalId: null, class: "non-review" },
  { opencodeId: "explore", canonicalId: null, class: "non-review" },
  { opencodeId: "compaction", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "title", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "summary", canonicalId: null, class: "internal-non-review" },
];

const ADAPTER_GUARD_IDS = [
  "browser-snapshot-credential-guard",
  "destructive-command-guard",
  "review-seat-guard",
] as const;

const ADAPTER_ABSENT_GUARD_IDS = new Set(["operator-stage-approval"]);

function objectValue(value: unknown, path: string): Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new Error(`${path} must be an object`);
  }
  return value as Record<string, unknown>;
}

function arrayValue(value: unknown, path: string): unknown[] {
  if (!Array.isArray(value)) throw new Error(`${path} must be an array`);
  return value;
}

function stringValue(value: unknown, path: string): string {
  if (typeof value !== "string" || value === "") throw new Error(`${path} must be a non-empty string`);
  return value;
}

function readJsonObject(path: string): Record<string, unknown> {
  let parsed: unknown;
  try {
    parsed = JSON.parse(readFileSync(path, "utf-8"));
  } catch (error) {
    throw new Error(`invalid JSON in ${path}: ${String(error)}`);
  }
  return objectValue(parsed, path);
}

function opencodeAgentId(path: string): string {
  return path.replace(/^agents\//, "").replace(/\.md$/, "");
}

function isReviewAgent(agent: CanonicalAgent): boolean {
  return agent.id.startsWith("soleur:engineering:review:") || agent.id === "soleur:engineering:research:git-history-analyzer";
}

function guardTuples(root: string): GuardTuple[] {
  const document = readJsonObject(join(root, "hooks", "hooks.json"));
  const hooks = objectValue(document["hooks"], "hooks.json hooks");
  const registrations = arrayValue(hooks["PreToolUse"], "hooks.json PreToolUse");
  const found = new Map<string, GuardTuple>();
  const ordered: GuardTuple[] = [];
  for (const [index, value] of registrations.entries()) {
    const registration = objectValue(value, `PreToolUse[${index}]`);
    const commands = arrayValue(registration["hooks"], `PreToolUse[${index}].hooks`);
    for (const [hookIndex, hookValue] of commands.entries()) {
      const hook = objectValue(hookValue, `PreToolUse[${index}].hooks[${hookIndex}]`);
      const command = stringValue(hook["command"], `PreToolUse[${index}].hooks[${hookIndex}].command`);
      const match = command.match(/hooks\/([a-z0-9-]+)\.sh/);
      if (match === null) throw new Error(`unsupported guard command: ${command}`);
      const id = match[1];
      if (ADAPTER_ABSENT_GUARD_IDS.has(id)) continue;
      if (!(ADAPTER_GUARD_IDS as readonly string[]).includes(id)) {
        throw new Error(`unclassified PreToolUse guard requires an explicit adapter disposition: ${id}`);
      }
      if (found.has(id)) throw new Error(`duplicate guard registration: ${id}`);
      const tuple: GuardTuple = { id, script: `hooks/${id}.sh` };
      found.set(id, tuple);
      ordered.push(tuple);
    }
  }
  const missing = ADAPTER_GUARD_IDS.filter((id) => !found.has(id));
  if (missing.length > 0) throw new Error(`missing required guard registrations: ${missing.join(", ")}`);
  return ordered;
}

function agentClassifications(root: string): AgentClassification[] {
  const classifications = BUILT_IN_CLASSIFICATIONS.map((entry) => ({ ...entry }));
  for (const agent of walkAgents(root)) {
    classifications.push({
      opencodeId: opencodeAgentId(agent.path),
      canonicalId: agent.id,
      class: isReviewAgent(agent) ? "review" : "non-review",
    });
  }
  classifications.sort((a, b) => a.opencodeId.localeCompare(b.opencodeId));
  const seen = new Set<string>();
  for (const entry of classifications) {
    if (seen.has(entry.opencodeId)) throw new Error(`duplicate OpenCode agent id: ${entry.opencodeId}`);
    seen.add(entry.opencodeId);
  }
  return classifications;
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

function frontmatter(path: string): Record<string, unknown> {
  const raw = readRegularUtf8(path);
  const match = raw.match(/^---\n([\s\S]*?)\n---\n?/);
  if (!match) return {};
  try {
    return (parseYaml(match[1]) ?? {}) as Record<string, unknown>;
  } catch (error) {
    // A YAML error with no path is unactionable; the generator walks ~70 files and the first
    // broken one must say which. `--check` and a write both exit non-zero with this text.
    throw new Error(`invalid YAML frontmatter in ${path}: ${String(error)}`);
  }
}

function frontmatterString(path: string, key: string): string {
  const value = frontmatter(path)[key];
  return typeof value === "string" ? value : "";
}

/** YAML-safe double-quoted scalar. Descriptions carry `:` and `;` and must not break the parser. */
function yamlQuote(value: string): string {
  const escaped = value
    .replace(/\\/g, "\\\\")
    .replace(/"/g, '\\"')
    .replace(/\n/g, "\\n")
    .replace(/\r/g, "\\r")
    .replace(/\t/g, "\\t")
    .replace(/[\u0000-\u001f\u007f\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);
  return `"${escaped}"`;
}

/** Walk `<root>/agents/**` and return entries sorted by canonical id (deterministic output). */
export function walkAgents(root: string): CanonicalAgent[] {
  const agentsDir = join(root, "agents");
  const found: CanonicalAgent[] = [];
  const visit = (dir: string): void => {
    for (const entry of readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const full = join(dir, entry.name);
      if (entry.isSymbolicLink()) {
        throw new Error(`Refusing symbolic link in canonical agents tree: ${full}`);
      }
      if (entry.isDirectory()) {
        visit(full);
        continue;
      }
      if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
      const repoRelative = `agents/${relative(agentsDir, full).split("\\").join("/")}`;
      found.push({
        path: repoRelative,
        id: pathToAgentId(repoRelative),
        description: frontmatterString(full, "description"),
      });
    }
  };
  visit(agentsDir);
  return found.sort((a, b) => a.id.localeCompare(b.id));
}

function walkCommands(root: string): string[] {
  const commandsDir = join(root, "commands");
  return readdirSync(commandsDir, { withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name.endsWith(".md"))
    .map((entry) => entry.name.replace(/\.md$/, ""))
    .sort();
}

function agentStub(agent: CanonicalAgent): string {
  return [
    "---",
    "mode: subagent",
    `description: ${yamlQuote(agent.description)}`,
    // No `model:` line, deliberately. Canonical agents carry Claude Code SKU aliases
    // (`sonnet`, `opus`) or the literal `inherit`; neither is an OpenCode `provider/model`
    // id, and measurement §3.1 shows an agent carrying `model: inherit` is dropped from
    // `GET /api/agent` entirely — the first draft emitted it and all 67 stubs were invisible.
    // Omitting the key is what actually expresses "inherits the session model".
    "---",
    "",
    `Stub for the canonical agent \`${agent.id}\`. OpenCode derives an agent's id from this`,
    "file's path, so the canonical `name:` frontmatter is deliberately not repeated here.",
    "",
    `Read and follow the canonical agent definition at \`${PLUGIN_ROOT_TOKEN}/${agent.path}\`,`,
    "then work as that agent.",
    "",
  ].join("\n");
}

function commandStub(name: string, description: string, record: Record<string, unknown>): string {
  const lines = ["---"];
  if (description !== "") lines.push(`description: ${yamlQuote(description)}`);
  // Carried so the canonical "operator-typed only" intent is not dropped on the stub. The key
  // is measured honored on this harness for skills (§2.3: 8 of 9 registered `autoinvoke:
  // false`); its effect on commands is unmeasured, and unknown frontmatter keys are ignored
  // (§4.0 registers by filename stem), so carrying it is safe in either world.
  if (record["disable-model-invocation"] === true) lines.push("disable-model-invocation: true");
  lines.push(
    "---",
    "",
    `Run the canonical \`${name}\` command. Its full definition lives at`,
    `\`${PLUGIN_ROOT_TOKEN}/commands/${name}.md\`; read and follow it.`,
    "",
    "Arguments passed to this command are:",
    "",
    "$ARGUMENTS",
    "",
  );
  return lines.join("\n");
}

/**
 * The adapter's public config keys and private runtime authority, as one definition. Canonical
 * hooks/agents are read from `canonicalRoot`; public paths are emitted from `publicRoot` (the
 * token when the tree is committed). Keeping those roots separate prevents a fixture or an
 * installed copy from proving its own authority. The installer unions only `skills` and
 * `instructions` into operator config; private members never take that path.
 */
export function configFragmentValues(canonicalRoot: string, publicRoot = PLUGIN_ROOT_TOKEN): ConfigFragment {
  return {
    skills: [join(publicRoot, "skills")],
    instructions: [join(publicRoot, ADAPTER_DIR, "INSTRUCTIONS.md")],
    bashGuards: guardTuples(canonicalRoot),
    agentClassifications: agentClassifications(canonicalRoot),
    defaultPolicy: "deny-unclassified",
  };
}

function configFragment(canonicalRoot: string, publicRoot = PLUGIN_ROOT_TOKEN): string {
  return `${JSON.stringify(configFragmentValues(canonicalRoot, publicRoot), null, 2)}\n`;
}

function instructions(): string {
  return [
    "# Soleur on OpenCode — routing",
    "",
    "Generated by `scripts/sync-opencode-adapter.ts`. Do not edit by hand.",
    "",
    "## Skills",
    "",
    "Soleur skills register from the canonical tree through the `skills` config key, so this",
    "harness has no generated skill tree. A skill id is the **bare directory basename**",
    "(`plan`, `one-shot`, `work`): there is no `soleur:` namespace here (measurement §2.3).",
    "",
    "Canonical Soleur prose is written for Claude Code and says `soleur:<name>`. On this",
    "harness that prefix is dropped: invoke `soleur:plan` as `plan`. An agent-read document",
    "keeps the canonical form; an operator-typed or tool-invoked reference is bare.",
    "",
    "## Agents",
    "",
    "An agent id is derived from its file path, not from frontmatter `name:`, so",
    "`soleur:engineering:cto` is spawned as `engineering/cto` (measurement §3.0). Every",
    "Soleur agent is generated with `mode: subagent`; without that field an agent registers",
    "as primary and the `subagent` tool cannot reach it.",
    "",
    "Spawn subagents through the **`subagent`** tool. It takes the path-derived id",
    "(`engineering/cto`), a one-line `description`, and a complete `prompt` — the child sees",
    "nothing but that prompt. Foreground waits for the result; `background: true` returns",
    "immediately and notifies the parent when the child finishes.",
    "",
    "**Nesting depth is one.** A spawned child must not spawn further children: when a skill's",
    "step says *the leader spawns X*, the leader is the session that invoked the skill. A child",
    "that finds it needs a specialist reports back instead of delegating.",
    "",
    "## Adapter freshness",
    "",
    "The installed `agents/`, `commands/`, `plugins/soleur-plugin.ts` and `soleur/INSTRUCTIONS.md`",
    "are a snapshot of this checkout. A stale installed copy omits newer agents and a spawn fails",
    "with `Unknown agent: <path-derived-id>`. The canonical go command body is read fresh from the",
    "checkout and runs `install-opencode-adapter.ts --check` (then the idempotent installer on",
    "drift); the installed plugin's `setup` hook runs the same check each time the plugin loads",
    "and injects a session notice. After a refresh, restart OpenCode before spawning agents — a",
    "running server does not reload agent stubs. Check with",
    "`bun \"${CLAUDE_PLUGIN_ROOT}/scripts/install-opencode-adapter.ts\" --check` (it reports",
    "`MISSING`/`STALE`/`EXTRA`); refresh with the same command WITHOUT `--check`, or run",
    "`opencode debug agents` to list registered ids.",
    "",
    "## Commands",
    "",
    "`/go`, `/help`, `/sync` and `/version` register from the **config directory's** `commands/`",
    "(`install-opencode-adapter.ts` copies `opencode/commands/*.md` there). The committed tree's",
    "`opencode/commands/` is the source the installer copies, not a discovery root. If `/go` is",
    "absent, the adapter is not installed: run",
    "`bun \"${CLAUDE_PLUGIN_ROOT}/scripts/install-opencode-adapter.ts\" --check` (see *Paths and",
    "entry points* below for the token) — it names what is missing (measurement §4.0).",
    "",
    "A stub's body carries the literal text `$ARGUMENTS`. OpenCode's docs say the token is",
    "replaced with the invocation's arguments (§4.0 is docs-sourced, not measured); the stub is",
    "written on that basis. If the token is still present when the command runs, read it as the",
    "arguments you were given — the stub's job is to route you, not to parse them.",
    "",
    "## Paths and entry points",
    "",
    "Soleur's canonical prose calls scripts as `bash \"${CLAUDE_PLUGIN_ROOT}/<path>\"`, with the",
    "token substituted at delivery time on Claude Code. **Nothing on this harness substitutes",
    "it**, so a copied call reaches the shell with the token expanded to nothing, collapses to a",
    "workdir-relative path, and surfaces as `source=none verified=false` in the `go` gate rather",
    "than as anything that looks like a missing variable.",
    "",
    "The resolved root for this install is the line below — the installer rewrites it when it",
    "copies this file:",
    "",
    "    " + PLUGIN_ROOT_TOKEN,
    "",
    "Before running any canonical `bash` call, type that absolute path in place of the token. It",
    "is the prefix for every path in the plugin (`skills/`, `agents/`, `commands/`, `hooks/`,",
    "`scripts/`) and the prefix of the `skills` entry in `opencode.json`, so either source",
    "disambiguates the other. Do not export or default a variable for it: the value is a literal",
    "path here. A `subagent` child does not inherit your shell environment, so hand it the",
    "absolute path in its prompt rather than assuming a variable exists.",
    "",
    "## Tools",
    "",
    "Canonical Soleur prose names Claude Code tools. This table is the translation, and the",
    "property it is held to is that **every** name Soleur's agent-read corpus uses has a row",
    "here (`test/harness-tool-map.test.ts`). The OpenCode side is the V2 built-in set",
    "(measurement §12.8); V1 called the shell tool `bash` and V2 calls it `shell`.",
    "",
    "| Soleur instruction | OpenCode execution |",
    "| --- | --- |",
    "| Read / Glob / Grep | `read`, `glob`, `grep` |",
    "| Write / Edit / MultiEdit | `write` for a new file, `edit` for a change (`replaceAll` replaces every match, which is all `MultiEdit` ever was); `patch` adds, moves or deletes several files in one call on the models that expose it |",
    "| Bash / Shell | `shell`. Set `workdir` instead of putting `cd` in the command, `timeout` in milliseconds, and `background: true` for a long-running process |",
    "| Skill `soleur:<name>` | The `skill` tool with the **bare** id: load `soleur:plan` as `plan`. The id must be in the advertised set, so a wrong one fails loudly instead of silently loading nothing |",
    "| Task / Agent / spawn_subagent | The `subagent` tool with the path-derived id (`engineering/cto`) |",
    "| AskUserQuestion | `question` — a real blocking prompt with a free-form answer always available |",
    "| TodoWrite / TodoRead | No `todo` tool exists. Track the steps in the skill's own Markdown, or in a scratch file in the project |",
    "| Monitor / AwaitShell / TaskOutput | `shell` with `background: true` returns immediately and notifies the session when the process finishes, retaining the full output in a managed file. There is no await/poll primitive and no background output reader; for a wait-until-event watch, run a bounded `shell` poll loop and keep progress visible |",
    "| WebSearch / WebFetch / ToolSearch | `websearch`, `webfetch`. No tool-search tool exists: the built-in set is advertised up front, so name the tool the step wants |",
    "| SendMessage / ListAgents | No equivalent. `subagent` starts a child and, in the background form, notifies on completion — there is no message-without-a-turn and no enumeration. Pass the returned `sessionID` to continue that same child |",
    "| TaskCreate / TaskGet / TaskList / TaskUpdate / TaskStop | No equivalent, and no inventory of running children exists. Track steps in the skill's own Markdown or a project file |",
    "| RemoteTrigger / PushNotification / ScheduleWakeup / CronCreate / CronDelete / CronList | No equivalent. Report the unsupported gate rather than simulating it — a scheduled or push-triggered step that silently does not fire is worse than one that refuses |",
    "| EnterWorktree / ExitWorktree | No equivalent, and normally not needed: `worktree-manager.sh` creates the worktree itself. Only its exit code 75 asks for them, when a sandbox keeps `.git/worktrees` read-only. If that exit appears here, rerun the same command outside the sandbox, with approval where that is needed. Report the unsupported gate only if that is refused or not possible; do not commit on the main checkout |",
    "| NotebookEdit | No equivalent; edit the file with `edit` |",
    "| Workflow scripts | Translate the orchestration into `subagent` calls; do not execute Claude tool calls as shell JavaScript |",
    "",
    "A gate with no OpenCode equivalent is stated as unsupported above, never silently",
    "skipped — the same posture the hook ledger takes. A step that cannot fire must say so.",
    "",
    "## Hooks and completion",
    "",
    "The plugin module `plugin.ts` (installed as `<configdir>/plugins/soleur-plugin.ts`) is the hook",
    "carrier. `.claude/hooks/opencode-dispositions.tsv` is its ledger: one row per canonical",
    "registration, every row carrying a disposition, so a gate with no equivalent here is",
    "**reported, never silently skipped**.",
    "",
    "OpenCode V2 has **no Stop hook**. Every hook surface communicates only by mutating the event",
    "object it is handed, and `ctx.event.subscribe` is a one-way iterator with no return channel,",
    "so no hook can defer a stop, force a continuation, or veto a completion. Soleur's completion",
    "marker is therefore **advisory** on this harness: a session that goes quiet is observed and",
    "nothing more. The structural checks inside the invoked skill are the contract, and the marker",
    "is a report, not a gate.",
    "",
    "The resolved-plugin-root `opencode/opencode.json` is the sole adapter-owned runtime authority",
    "document. Its ordered `bashGuards` and exact `agentClassifications` are validated from `unknown`",
    "against the canonical agent walk, independent manifest, `hooks.json`, nonempty scripts, reviewed",
    "built-ins, and the live registry before every shell or execute classification. The policy is",
    "`defaultPolicy: \"deny-unclassified\"`: missing, non-string, malformed, unknown, stale, or",
    "unreadable identity or authority data denies before any guard runs. Valid extra custom registry",
    "IDs do not invalidate installation, but remain unclassified and default-deny when they call.",
    "",
    "Generated guards run in canonical order: browser credential, destructive command, then review",
    "seat. Verified main and known non-review shell calls retain first-decision-wins and receive no",
    "`agent_type`. Only an exact review-subset identity receives its canonical `agent_type`; those",
    "calls evaluate every generated guard and aggregate `deny > ask > allow` in canonical order.",
    "An unprefixed review shell canary is denied `RS-PREFIX` before execution. Arriving deny is never",
    "relaxed, and a guard that cannot run is a deny, never an implicit allow (measurement §12.2).",
    "",
    "Top-level `execute` is separate from Bash capture. On `tool.execute.before`, the same fresh",
    "authority classifies `event.agent`: exact review identities receive structured `Tool.Error`",
    "(wire `error.type`: `tool.execution` on OpenCode v2.6.6) `RS-EXECUTE` before execution; unknown,",
    "malformed, invalid, or stale authority receives `GUARD_RUN_FAILURE`. Verified main and known",
    "non-review execute behavior is unchanged. JavaScript never enters Bash guards, nested tools",
    "retain independent hooks, and shell `execute.before` remains capture-only for `input.workdir`",
    "and non-empty `input.command` (never throwing into the real ask).",
    "",
    "Enhanced review panels require `SEAT_GUARD_ACTIVE coverage=opencode-runtime` plus fresh direct",
    "shell `RS-PREFIX` and execute `RS-EXECUTE` evidence on the same exact head/config/authority/",
    "registry digests. Legacy ACTIVE, `reference=none`, INACTIVE, DISABLED, stale, missing,",
    "unreadable, printed, reply-only, classifier-only, static-only, earlier-head, mismatched, or",
    "unsupported-seat evidence aborts before any seat. Direct export is filtered fail-closed and",
    "transiently inspected; only minimized evidence with an independent random ID is persisted.",
    "The plugin writes its direct-host-registration `execute.before` attestation outside the",
    "generator-owned `opencode/` tree at `${XDG_STATE_HOME:-$HOME/.local/state}/soleur/opencode-tool-surface-<hash>.json`",
    "(overridable via `SOLEUR_OPENCODE_TOOL_SURFACE_FILE` and `seat-guard-preflight.sh --tool-surface-file`).",
    "Outside `jikig-ai/soleur` (or on any vendored copy), enhanced preflight requires",
    "`--expected-authority-digest <sha256>` or an independent `--authority-root`.",
    "",
    "Invalid or stale authority fails closed. Recovery is regenerate from a trusted canonical source,",
    "reinstall, restart OpenCode, then rerun enhanced preflight and both canaries. A vendored copy",
    "cannot prove its own freshness: enhanced coverage requires independent `--authority-root` or",
    "`--expected-authority-digest`; missing independent proof is `authority-unverified`, never a",
    "file-presence success. A refresh does not reload agents or hooks in a running server.",
    "",
    "**One canonical gate is absent here, and its consequence is a refusal you cannot talk around.**",
    "`hooks/operator-stage-approval.sh` is what mints the digest-bound approval receipt a staged",
    "`--apply` consumes, and no OpenCode surface can both rewrite the command and ask in the same",
    "decision (ADR-264). So `plugins/soleur/scripts/lib/operator-script.sh`'s `soleur_op_stage_gate`",
    "finds no receipt and exits **75** (`SOLEUR_BOOTSTRAP_APPROVAL_REQUIRED`). The typed-`yes`",
    "fallback is gated on `-t 0`/`-t 1` **and** `! soleur_op_in_agent_harness`, which recognises",
    "`OPENCODE` (alongside `CLAUDECODE`/`CLAUDE_CODE_ENTRYPOINT`), so that arm is closed here too:",
    "direct `shell` calls have no tty (`fd 0/1/2` are pipes, measured on OpenCode 2.1.2), and even if",
    "a child allocates a pseudo-terminal (`script`, `python pty`), `OPENCODE` keeps the fallback",
    "refused because a terminal inside an agent harness is not evidence of a person. **No receipt can",
    "be minted on this harness**, so a staged `--apply` refuses rather than approving. Nothing is",
    "approved silently.",
    "",
    "A degraded hook decision — a shell call whose `workdir` could not be correlated, or a runtime",
    "with no usable `tool.execute.before` surface — is announced on stderr **and** written to the",
    "event log when `SOLEUR_OPENCODE_EVENT_LOG` names a file (its parent directory must exist; unset",
    "means no log). The same notice names lost top-level execute refusal; enhanced review coverage",
    "is unsupported and no panel may infer it from the announcement. Whether your terminal surfaces",
    "plugin stderr is not something this adapter measured, so arm the log when you need certainty.",
    "A `shell` call whose `workdir` cannot be used is **prompted** rather than run unchecked — the",
    "guards still run, against the session directory, and only their declining becomes the prompt.",
    "",
    "The post-compaction re-read is **armed, not guaranteed**, unlike Codex and Devin:",
    "`ctx.session.hook(\"compaction\")` sets state and the next `ctx.session.hook(\"context\")`",
    "re-injects the rule corpus plus the re-read directive. §12.3 captured that `context` fire",
    "once; §14.0 records a later probe where it did **not** fire, unreconciled (#10587). No",
    "compaction-support claim is published from this. Operationally: after a compaction you",
    "notice, re-read `AGENTS.rules.md` yourself rather than assuming the injection happened.",
    "What is not reproduced at all is `compaction-state.sh`'s transcript-bounded window",
    "bookkeeping, which counts `compact_boundary` records in a Claude Code transcript this",
    "harness has no equivalent of.",
    "",
    "## Uninstall / removal",
    "",
    "There is **no `--uninstall` flag** on `install-opencode-adapter.ts` today (tracked in",
    "#10591 item 4), so removal is done by hand against the config dir the installer wrote to.",
    "Four things were created; remove all four, because a partial removal is worse than none:",
    "",
    "1. **The generated `agents/` and `commands/` stubs.** These directories are **shared** with",
    "   the operator, so delete only the files whose body names the canonical plugin path (the",
    "   stubs' signature) — never the whole directory.",
    "2. **`<configdir>/soleur/`** — the installed instructions tree.",
    "3. **`<configdir>/plugins/soleur-plugin.ts`** — the hook carrier. Leaving it behind keeps",
    "   Soleur live after you meant to remove it: it still classifies calls and re-injects the rule",
    "   corpus on every session. A missing or unresolvable plugin root fails closed on fresh authority",
    "   and registry validation; it is not a silent allow and not a leftover-file success.",
    "4. **The `skills` and `instructions` entries the installer added to `<configdir>/opencode.json`.**",
    "   Edit the file and drop those two keys; leaving them behind points OpenCode at a tree that",
    "   no longer exists.",
    "",
    "Do **not** use `install-opencode-adapter.ts --check` to confirm removal. It is an",
    "idempotence check for an *installed* adapter: it reports `MISSING` for every path it expects",
    "and exits 1, so a correct removal is indistinguishable from a broken install. Verify by hand",
    "instead — the four paths above are absent, and a fresh OpenCode session no longer",
    "re-injects the Soleur rule corpus or emits a `[soleur] guard-run-failure` /",
    "`[soleur] authority-invalid` line.",
    "",
  ].join("\n");
}

/**
 * Every file this generator owns, keyed by plugin-root-relative path.
 * The map is the whole truth: `--check` compares the committed tree against it.
 */
export function expectedOpenCodeAdapter(root: string, publicRoot = PLUGIN_ROOT_TOKEN): Map<string, string> {
  const files = new Map<string, string>();
  for (const agent of walkAgents(root)) {
    // The stub path IS the id: `agents/engineering/cto.md` → `opencode/agents/engineering/cto.md`
    // → id `engineering/cto` (measurement §3.0). Renaming it silently changes the id.
    files.set(`${ADAPTER_DIR}/agents/${agent.path.slice("agents/".length)}`, agentStub(agent));
  }
  for (const name of walkCommands(root)) {
    const record = frontmatter(join(root, "commands", `${name}.md`));
    const description = typeof record["description"] === "string" ? record["description"] : "";
    files.set(`${ADAPTER_DIR}/commands/${name}.md`, commandStub(name, description, record));
  }
  files.set(`${ADAPTER_DIR}/opencode.json`, configFragment(root, publicRoot));
  files.set(`${ADAPTER_DIR}/INSTRUCTIONS.md`, instructions());
  return files;
}

/** Committed files under `opencode/`, plugin-root-relative. */
function committedOpenCodeAdapter(root: string): string[] {
  const adapterDir = join(root, ADAPTER_DIR);
  const found: string[] = [];
  const visit = (dir: string): void => {
    let entries;
    try {
      entries = readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries.sort((a, b) => a.name.localeCompare(b.name))) {
      const full = join(dir, entry.name);
      if (entry.isDirectory()) {
        visit(full);
        continue;
      }
      if (entry.name === ".gitkeep") continue;
      found.push(`${ADAPTER_DIR}/${relative(adapterDir, full).split("\\").join("/")}`);
    }
  };
  visit(adapterDir);
  return found.sort();
}

/** Drift between the committed tree and a fresh walk. Empty means clean. */
export function openCodeAdapterProblems(root: string, publicRoot = PLUGIN_ROOT_TOKEN): string[] {
  const expected = expectedOpenCodeAdapter(root, publicRoot);
  const problems: string[] = [];
  for (const [path, content] of expected) {
    const full = join(root, path);
    try {
      if (readFileSync(full, "utf-8") !== content) problems.push(`DRIFT: ${path}`);
    } catch {
      problems.push(`MISSING: ${path}`);
    }
  }
  // A source file is not compared byte-for-byte, but its absence is a defect: a tree that
  // dropped its hook module would otherwise pass with every generated stub intact.
  for (const path of ADAPTER_SOURCE_FILES) {
    if (!existsSync(join(root, path))) problems.push(`MISSING-SOURCE: ${path}`);
  }
  for (const path of committedOpenCodeAdapter(root)) {
    if (!expected.has(path) && !isAdapterSource(path)) problems.push(`EXTRA: ${path}`);
  }
  return problems.sort();
}

/** Write the whole tree, then report the post-write check (which catches stale extras). */
export function writeOpenCodeAdapter(root: string, publicRoot = PLUGIN_ROOT_TOKEN): string[] {
  const expected = expectedOpenCodeAdapter(root, publicRoot);
  for (const [path, content] of expected) {
    const full = join(root, path);
    mkdirSync(dirname(full), { recursive: true });
    writeFileSync(full, content);
  }
  // A file the generator no longer emits is not removed by writing; surface it so a stale
  // stub cannot sit in the tree looking supported.
  for (const path of committedOpenCodeAdapter(root)) {
    if (!expected.has(path) && !isAdapterSource(path)) rmSync(join(root, path), { force: true });
  }
  return openCodeAdapterProblems(root, publicRoot);
}

export function parseRoot(argv: readonly string[]): string {
  const index = argv.indexOf("--root");
  if (index === -1) return PLUGIN_ROOT;
  const value = argv[index + 1];
  if (value === undefined) throw new Error("--root requires a directory");
  return resolve(value);
}

const USAGE = [
  "Usage: bun plugins/soleur/scripts/sync-opencode-adapter.ts [--root DIR] [--check] [--help]",
  "",
  "  --root DIR   plugin root to walk (default: this checkout)",
  "  --check      compare the committed tree against a fresh walk; write nothing",
  "  --help, -h   print this text and exit 0 without writing",
].join("\n");

/**
 * Every argument must be known. Silently ignoring an unknown flag means a typo (`--chek`)
 * takes the WRITE path while the operator believes they asked for a check — the direction that
 * destroys a tree. Exit 2 is the usage-error convention, distinct from a drift's exit 1.
 */
function validateArgs(argv: readonly string[]): void {
  const withValue = new Set(["--root"]);
  const known = new Set([...withValue, "--check", "--help", "-h"]);
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      console.log(USAGE);
      process.exit(0);
    }
    if (!known.has(arg)) {
      console.error(`unknown argument: ${arg}\n${USAGE}`);
      process.exit(2);
    }
    if (withValue.has(arg)) i += 1; // the value is consumed; its own leading dash is never validated
  }
}

function main(): void {
  const argv = process.argv.slice(2);
  validateArgs(argv);
  const root = parseRoot(argv);
  const problems = argv.includes("--check") ? openCodeAdapterProblems(root) : writeOpenCodeAdapter(root);
  if (problems.length > 0) {
    for (const problem of problems) console.error(problem);
    process.exit(1);
  }
  if (argv.includes("--check")) console.log("opencode-adapter ok");
}

if (import.meta.main) main();
