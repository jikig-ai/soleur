/**
 * Fail-closed Node.js ESM core for the Soleur DSH plugin adapter (ADR-357).
 *
 * Pure Node.js ESM (`node:` built-ins only, `import.meta.dirname`, `erasableSyntaxOnly`,
 * zero `@deepseek-ai/*` runtime imports). Reads canonical `hooks/hooks.json` and
 * `.claude-plugin/agents.manifest.json` directly via bounded `O_NOFOLLOW | O_NONBLOCK`
 * reads and invokes canonical `plugins/soleur/hooks/*.sh` scripts via `spawnSync` (ADR-245).
 *
 * @module plugins/soleur/dsh/plugin
 */

import { spawnSync } from "node:child_process";
import {
  closeSync,
  constants as fsConstants,
  existsSync,
  fstatSync,
  lstatSync,
  openSync,
  readdirSync,
  readSync,
  realpathSync,
} from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";

/** Pinned upstream `@deepseek-ai/dsh` version measured in Slice 0 (`measurements.md`). */
export const PINNED_DSH_VERSION = "0.3.0-rc.5";

/** Prominent one-time first-load privacy, preview, and trademark notice (CLO Guardrails 1 & 2). */
export const DSH_PRIVACY_WARNING =
  `[soleur-dsh] Developer Preview (tested on @deepseek-ai/dsh@${PINNED_DSH_VERSION}). ` +
  "WARNING: DeepSeek Harness enables 'Upload session log when using the official model API' by default, " +
  "ships OpenTelemetry telemetry, and runs auxiliary background tasks (titles, Timeline, Auto review) that " +
  "may send repository/session context to DeepSeek endpoints even on third-party or local models. " +
  "Review and disable those settings before running on proprietary or EU/regulated repositories. " +
  "DeepSeek is an independent third-party local tool you choose and operate, not a Soleur/Jikigai processor or sub-processor. " +
  "DeepSeek Harness is a registered trademark of DeepSeek; Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.";

/** Agent classification used for fail-closed guard dispatch and worktree grant checks. */
export type DshAgentClass = "main" | "non-review" | "review";

/** Built-in DSH presets classified as non-review main agents (`measurements.md` Anchor 5). */
export const DSH_BUILT_IN_CLASSIFICATIONS: Readonly<Record<string, DshAgentClass>> = {
  standard: "main",
  chat: "main",
  ptc: "main",
  minimal: "main",
  cordis: "main",
};

/** Prefix identifying report-only review seats (`review-seat-guard.sh` `SCOPE_RE`). */
export const DSH_REVIEW_AGENT_PREFIX = "soleur:engineering:review:";

/** Non-review-prefix agents that participate in report-only review panels (ADR-339). */
export const DSH_REVIEW_EXTRA_AGENTS: ReadonlySet<string> = new Set([
  "soleur:engineering:research:git-history-analyzer",
]);

/** Lowercase shell wire tool names intercepted and normalized to `"Bash"` for canonical guards. */
const SHELL_WIRE_TOOLS: ReadonlySet<string> = new Set(["bash", "shell", "pwsh", "exec"]);

/** Lowercase file-mutation wire tool names unconditionally denied on report-only review presets (ADR-339). */
const REVIEW_WRITE_TOOLS: ReadonlySet<string> = new Set([
  "write",
  "edit",
  "apply_patch",
  "multiedit",
  "notebookedit",
]);

/**
 * Closed allowlist of non-shell tools permitted on report-only review presets (AP-025).
 * Excludes `write`/`edit`/`apply_patch`, `subagent`/`subagent_fork` (privilege escalation),
 * `workflow`, `web_fetch`, and `web_search` (egress bypass of `RS-NET`).
 */
const REVIEW_ALLOWED_NON_SHELL_TOOLS: ReadonlySet<string> = new Set([
  "read",
  "read_image",
  "glob",
  "grep",
  "skill",
  "send_message",
  "list_agents",
  "wait_agent",
  "todo_write",
  "get_goal",
  "team_task_list",
  "team_task_get",
  "job_output",
  "job_list",
]);

/** Hooks intentionally excluded from `tools/pre-execute` Bash dispatch (`dsh-dispositions.tsv`). */
const EXCLUDED_PRE_TOOL_GUARDS: ReadonlySet<string> = new Set(["operator-stage-approval.sh"]);

const MAX_AUTHORITY_BYTES = 4 * 1024 * 1024;
const MAX_RULES_BYTES = 512 * 1024;
const MAX_GITFILE_BYTES = 8 * 1024;
const GUARD_TIMEOUT_MS = 12_000;
const SKILL_NAME_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

/** Canonical agent entry parsed from `.claude-plugin/agents.manifest.json`. */
export interface ManifestAgentEntry {
  readonly id: string;
  readonly path: string;
  readonly name: string;
  readonly description: string;
}

/** Validated bash guard script reference parsed from `hooks/hooks.json`. */
export interface CanonicalBashGuard {
  readonly id: string;
  readonly scriptPath: string;
}

/** Validated canonical authority snapshot loaded fresh from disk. */
export interface CanonicalAuthority {
  readonly pluginRoot: string;
  readonly bashGuards: readonly CanonicalBashGuard[];
  readonly agents: readonly ManifestAgentEntry[];
  readonly classifications: ReadonlyMap<string, DshAgentClass>;
}

/** Discriminated tool-call decision returned by {@link evaluateToolCall}. */
export type ToolCallDecision =
  | { readonly kind: "allow" }
  | { readonly kind: "ask"; readonly reason: string; readonly code?: string }
  | { readonly kind: "deny"; readonly reason: string; readonly code: string };

/** Discriminated result of {@link resolveValidatedGitCommonDir}. */
export type WorktreeResolution =
  | { readonly kind: "ok"; readonly gitCommonDir: string }
  | { readonly kind: "absent" }
  | {
      readonly kind: "denied";
      readonly code: "SOLEUR_DSH_WORKTREE_GRANT_DENIED";
      readonly reason: string;
    };

/** Input parameters for {@link evaluateToolCall}. */
export interface EvaluateToolCallInput {
  readonly pluginRoot: string;
  readonly toolName: string;
  readonly toolInput: unknown;
  readonly sessionDir: string;
  readonly agentPreset: unknown;
  readonly approvalPolicy: unknown;
  readonly authority?: CanonicalAuthority;
}

/** Dynamic DSH `agent_preset` descriptor constructed from canonical `agents.manifest.json`. */
export interface DshPresetSpec {
  readonly id: string;
  readonly name: string;
  readonly description: string;
  readonly agentPath: string;
  readonly agentClass: DshAgentClass;
  readonly disallowedTools: readonly string[];
}

/** Dynamic DSH slash command overlay descriptor (`/go`, `/sync`, `/help`, `/soleur-plan`). */
export interface DshCommandSpec {
  readonly name: string;
  readonly description: string;
  readonly inputHint: string;
  readonly sourcePath: string;
  readonly render: (rawInput: string) => string;
}

/** Canonical Soleur skill summary for DSH `ctx.skills.registerProvider`. */
export interface DshCanonicalSkillEntry {
  readonly name: string;
  readonly description: string;
  readonly path: string;
  readonly dirPath: string;
  readonly modelInvocable: boolean;
  readonly userInvocable: boolean;
}

function readBoundedRegularFile(filePath: string, maxBytes: number): string {
  const fd = openSync(filePath, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size <= 0 || stat.size > maxBytes) {
      throw new Error(`not a bounded non-empty regular file: ${filePath}`);
    }
    const buf = Buffer.allocUnsafe(stat.size + 1);
    let offset = 0;
    while (offset < buf.length) {
      const n = readSync(fd, buf, offset, buf.length - offset, null);
      if (n === 0) break;
      offset += n;
    }
    if (offset === 0 || offset > maxBytes) {
      throw new Error(`read size out of bounds: ${filePath}`);
    }
    return buf.subarray(0, offset).toString("utf8");
  } finally {
    closeSync(fd);
  }
}

function isVerifiedSoleurRoot(candidate: string): boolean {
  if (!isAbsolute(candidate)) return false;
  const manifestPath = join(candidate, ".claude-plugin", "plugin.json");
  try {
    const raw = readBoundedRegularFile(manifestPath, MAX_AUTHORITY_BYTES);
    const parsed = JSON.parse(raw) as unknown;
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) return false;
    return (parsed as Record<string, unknown>)["name"] === "soleur";
  } catch {
    return false;
  }
}

/**
 * Resolve the verified absolute Soleur plugin root from `import.meta.dirname` first
 * (preventing ambient env vars from hijacking the plugin checkout), falling back to
 * `DSH_SOLEUR_PLUGIN_ROOT` only if the module-relative root does not verify.
 * Anchors to `"/"` if unresolved so no relative path can ever load attacker-planted hooks.
 */
export function resolvePluginRoot(
  env: NodeJS.ProcessEnv = process.env,
  moduleDir: string = import.meta.dirname,
): string {
  const candidates = [resolve(moduleDir, ".."), env["DSH_SOLEUR_PLUGIN_ROOT"]];
  for (const candidate of candidates) {
    if (typeof candidate === "string" && candidate.length > 0 && isVerifiedSoleurRoot(candidate)) {
      return realpathSync(candidate);
    }
  }
  return "/";
}

/** Resolved plugin root for the current process (anchored at `"/"` if unverified). */
export const PLUGIN_ROOT: string = resolvePluginRoot();

/**
 * Load and validate canonical `hooks/hooks.json`, `.claude-plugin/agents.manifest.json`,
 * and non-empty `hooks/*.sh` scripts using `O_NOFOLLOW | O_NONBLOCK`.
 */
export function loadCanonicalAuthority(
  pluginRoot: string,
):
  | { readonly ok: true; readonly authority: CanonicalAuthority }
  | { readonly ok: false; readonly code: "AUTHORITY_INVALID"; readonly reason: string } {
  try {
    if (!isVerifiedSoleurRoot(pluginRoot)) {
      return {
        ok: false,
        code: "AUTHORITY_INVALID",
        reason: `unverified Soleur plugin root: ${pluginRoot}`,
      };
    }

    const hooksRaw = readBoundedRegularFile(join(pluginRoot, "hooks", "hooks.json"), MAX_AUTHORITY_BYTES);
    const hooksParsed = JSON.parse(hooksRaw) as unknown;
    if (typeof hooksParsed !== "object" || hooksParsed === null || Array.isArray(hooksParsed)) {
      return { ok: false, code: "AUTHORITY_INVALID", reason: "hooks.json root is not an object" };
    }
    const hooksMap = (hooksParsed as Record<string, unknown>)["hooks"];
    if (typeof hooksMap !== "object" || hooksMap === null || Array.isArray(hooksMap)) {
      return { ok: false, code: "AUTHORITY_INVALID", reason: "hooks.json missing hooks object" };
    }
    const preToolUse = (hooksMap as Record<string, unknown>)["PreToolUse"];
    if (!Array.isArray(preToolUse)) {
      return { ok: false, code: "AUTHORITY_INVALID", reason: "hooks.json missing PreToolUse array" };
    }

    const bashGuards: CanonicalBashGuard[] = [];
    const seenGuards = new Set<string>();
    for (const entry of preToolUse) {
      if (typeof entry !== "object" || entry === null || Array.isArray(entry)) continue;
      const matcher = (entry as Record<string, unknown>)["matcher"];
      if (typeof matcher !== "string" || !matcher.includes("Bash")) continue;
      const hooksArr = (entry as Record<string, unknown>)["hooks"];
      if (!Array.isArray(hooksArr)) continue;
      for (const h of hooksArr) {
        if (typeof h !== "object" || h === null || Array.isArray(h)) continue;
        const cmd = (h as Record<string, unknown>)["command"];
        if (typeof cmd !== "string") continue;
        const match = cmd.match(/hooks\/([a-z0-9._-]+\.sh)\b/);
        if (!match || !match[1]) continue;
        const scriptName = match[1];
        if (EXCLUDED_PRE_TOOL_GUARDS.has(scriptName) || seenGuards.has(scriptName)) continue;
        const scriptPath = join(pluginRoot, "hooks", scriptName);
        readBoundedRegularFile(scriptPath, MAX_AUTHORITY_BYTES);
        seenGuards.add(scriptName);
        bashGuards.push({ id: scriptName, scriptPath });
      }
    }

    if (bashGuards.length === 0) {
      return {
        ok: false,
        code: "AUTHORITY_INVALID",
        reason: "resolved bashGuards set is empty (fail-closed per AP-023)",
      };
    }

    const manifestRaw = readBoundedRegularFile(
      join(pluginRoot, ".claude-plugin", "agents.manifest.json"),
      MAX_AUTHORITY_BYTES,
    );
    const manifestParsed = JSON.parse(manifestRaw) as unknown;
    if (typeof manifestParsed !== "object" || manifestParsed === null || Array.isArray(manifestParsed)) {
      return { ok: false, code: "AUTHORITY_INVALID", reason: "agents.manifest.json root is not an object" };
    }
    const rawAgents = (manifestParsed as Record<string, unknown>)["agents"];
    if (!Array.isArray(rawAgents) || rawAgents.length === 0) {
      return { ok: false, code: "AUTHORITY_INVALID", reason: "agents.manifest.json has no agents" };
    }

    const agents: ManifestAgentEntry[] = [];
    const classifications = new Map<string, DshAgentClass>();
    for (const [k, v] of Object.entries(DSH_BUILT_IN_CLASSIFICATIONS)) {
      classifications.set(k, v);
    }

    for (const item of rawAgents) {
      if (typeof item !== "object" || item === null || Array.isArray(item)) {
        return { ok: false, code: "AUTHORITY_INVALID", reason: "malformed agent entry in manifest" };
      }
      const rec = item as Record<string, unknown>;
      const id = rec["id"];
      const agentPath = rec["path"];
      const name = rec["name"];
      const description = rec["description"];
      if (
        typeof id !== "string" ||
        id.length === 0 ||
        typeof agentPath !== "string" ||
        agentPath.length === 0 ||
        typeof name !== "string" ||
        name.length === 0 ||
        typeof description !== "string"
      ) {
        return { ok: false, code: "AUTHORITY_INVALID", reason: "invalid fields in agents.manifest.json entry" };
      }
      agents.push({ id, path: agentPath, name, description });
      const agentClass: DshAgentClass =
        id.startsWith(DSH_REVIEW_AGENT_PREFIX) || DSH_REVIEW_EXTRA_AGENTS.has(id)
          ? "review"
          : "non-review";
      classifications.set(id, agentClass);
    }

    return {
      ok: true,
      authority: { pluginRoot, bashGuards, agents, classifications },
    };
  } catch (err) {
    return {
      ok: false,
      code: "AUTHORITY_INVALID",
      reason: `canonical authority read failed: ${err instanceof Error ? err.message : String(err)}`,
    };
  }
}

/**
 * Classify a DSH session/agent preset against built-ins and canonical `agents.manifest.json`.
 * Explicit `null` (verified `presetForSession(session) === null` in headless mode) classifies as
 * `"main"`; `undefined`, empty string, non-string, or unknown preset IDs fail closed.
 */
export function classifyDshAgent(
  agentPreset: unknown,
  authority: CanonicalAuthority,
):
  | { readonly ok: true; readonly agentClass: DshAgentClass; readonly canonicalId: string | null }
  | { readonly ok: false; readonly code: "UNCLASSIFIED_AGENT"; readonly reason: string } {
  if (agentPreset === null) {
    return { ok: true, agentClass: "main", canonicalId: null };
  }
  if (typeof agentPreset !== "string" || agentPreset.length === 0) {
    return {
      ok: false,
      code: "UNCLASSIFIED_AGENT",
      reason: `missing or malformed agent_preset identity: ${String(agentPreset)}`,
    };
  }
  const agentClass = authority.classifications.get(agentPreset);
  if (agentClass === undefined) {
    return {
      ok: false,
      code: "UNCLASSIFIED_AGENT",
      reason: `unclassified DSH agent_preset '${agentPreset}' (defaultPolicy=deny-unclassified)`,
    };
  }
  const canonicalId = agentPreset.startsWith("soleur:") ? agentPreset : null;
  return { ok: true, agentClass, canonicalId };
}

function parseGuardOutput(stdout: string): { kind: "allow" | "ask" | "deny"; reason: string } | null {
  const trimmed = stdout.trim();
  if (trimmed === "") return { kind: "allow", reason: "" };
  try {
    const parsed = JSON.parse(trimmed) as unknown;
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) return null;
    const rec = parsed as Record<string, unknown>;
    const hookOut = rec["hookSpecificOutput"];
    if (typeof hookOut === "object" && hookOut !== null && !Array.isArray(hookOut)) {
      const ho = hookOut as Record<string, unknown>;
      const decision = ho["permissionDecision"];
      const reason = typeof ho["permissionDecisionReason"] === "string" ? ho["permissionDecisionReason"] : "";
      if (decision === "allow" || decision === "ask" || decision === "deny") {
        return { kind: decision, reason };
      }
    }
    const topDecision = rec["decision"];
    const topReason = typeof rec["reason"] === "string" ? rec["reason"] : "";
    if (topDecision === "block") return { kind: "deny", reason: topReason };
    return null;
  } catch {
    return null;
  }
}

function correlateWorkdir(toolInput: Record<string, unknown>, sessionDir: string): string | null {
  const rawWorkdir = toolInput["workdir"] ?? toolInput["cwd"];
  if (rawWorkdir === undefined || rawWorkdir === null || rawWorkdir === "") {
    return sessionDir;
  }
  if (typeof rawWorkdir !== "string" || rawWorkdir.includes("\0")) return null;
  return isAbsolute(rawWorkdir) ? rawWorkdir : resolve(sessionDir, rawWorkdir);
}

/**
 * Single fail-closed dispatch chokepoint for DSH tool calls (Guard 1).
 *
 * - Fails closed (`SOLEUR_DSH_GUARD_ERROR`) on empty/malformed `toolName`.
 * - Enforces closed read-only tool allowlist on `review` presets (denying `write`/`edit`/
 *   `apply_patch`/`subagent`/`subagent_fork`/`workflow`/`web_fetch`/`web_search`).
 * - Dispatches shell calls through canonical `bashGuards` via `spawnSync` with `deny > ask > allow`
 *   aggregation and degrades `ask` to `deny` under `approvalPolicy !== "ask"`.
 */
export function evaluateToolCall(input: EvaluateToolCallInput): ToolCallDecision {
  if (typeof input.toolName !== "string" || input.toolName.trim().length === 0) {
    return {
      kind: "deny",
      code: "SOLEUR_DSH_GUARD_ERROR",
      reason: "SOLEUR_DSH_GUARD_ERROR: missing or empty toolName in tool call payload",
    };
  }

  const normalizedTool = input.toolName.trim().toLowerCase();
  const isShell = SHELL_WIRE_TOOLS.has(normalizedTool);

  const auth = input.authority;
  let authority: CanonicalAuthority;
  if (auth !== undefined) {
    authority = auth;
  } else {
    const authRes = loadCanonicalAuthority(input.pluginRoot);
    if (!authRes.ok) {
      return {
        kind: "deny",
        code: authRes.code,
        reason: `${authRes.code}: ${authRes.reason}`,
      };
    }
    authority = authRes.authority;
  }

  const classRes = classifyDshAgent(input.agentPreset, authority);
  if (!classRes.ok) {
    return {
      kind: "deny",
      code: classRes.code,
      reason: `${classRes.code}: ${classRes.reason}`,
    };
  }

  if (!isShell) {
    if (classRes.agentClass === "review") {
      if (REVIEW_WRITE_TOOLS.has(normalizedTool)) {
        return {
          kind: "deny",
          code: "REVIEW_SEAT_WRITE_DENIED",
          reason: `REVIEW_SEAT_WRITE_DENIED: '${input.toolName}' is disallowed on report-only review preset '${String(input.agentPreset)}' (ADR-339, ADR-357)`,
        };
      }
      if (!REVIEW_ALLOWED_NON_SHELL_TOOLS.has(normalizedTool)) {
        return {
          kind: "deny",
          code: "REVIEW_SEAT_TOOL_DENIED",
          reason: `REVIEW_SEAT_TOOL_DENIED: '${input.toolName}' is not in the report-only review preset allowlist (ADR-339, ADR-357)`,
        };
      }
    }
    return { kind: "allow" };
  }

  if (typeof input.toolInput !== "object" || input.toolInput === null || Array.isArray(input.toolInput)) {
    return {
      kind: "deny",
      code: "GUARD_RUN_FAILURE",
      reason: "GUARD_RUN_FAILURE: malformed shell tool_input (AP-020 fail-closed)",
    };
  }

  const inputObj = input.toolInput as Record<string, unknown>;
  const cwd = correlateWorkdir(inputObj, input.sessionDir);
  if (cwd === null) {
    return {
      kind: "deny",
      code: "GUARD_RUN_FAILURE",
      reason: "GUARD_RUN_FAILURE: invalid workdir in shell tool_input",
    };
  }

  const envelope: Record<string, unknown> = {
    hook_event_name: "PreToolUse",
    tool_name: "Bash",
    tool_input: inputObj,
    cwd,
  };
  if (classRes.agentClass === "review" && classRes.canonicalId !== null) {
    envelope["agent_type"] = classRes.canonicalId;
  }
  const envelopeJson = JSON.stringify(envelope);

  let pendingAsk: { reason: string; guardId: string } | null = null;
  for (const guard of authority.bashGuards) {
    const run = spawnSync("bash", [guard.scriptPath], {
      input: envelopeJson,
      encoding: "utf8",
      timeout: GUARD_TIMEOUT_MS,
      env: {
        ...process.env,
        CLAUDE_PLUGIN_ROOT: authority.pluginRoot,
        DSH_SOLEUR_PLUGIN_ROOT: authority.pluginRoot,
        DSH_SOLEUR_RUNTIME: "1",
      },
    });

    if (run.error || run.signal !== null || run.status !== 0) {
      const detail = run.error?.message ?? (run.signal ? `signal ${run.signal}` : `exit ${String(run.status)}`);
      return {
        kind: "deny",
        code: "GUARD_RUN_FAILURE",
        reason: `GUARD_RUN_FAILURE: ${guard.id} failed (${detail})`,
      };
    }

    const parsed = parseGuardOutput(run.stdout ?? "");
    if (parsed === null) {
      return {
        kind: "deny",
        code: "GUARD_RUN_FAILURE",
        reason: `GUARD_RUN_FAILURE: ${guard.id} emitted unparseable decision JSON`,
      };
    }

    if (parsed.kind === "deny") {
      return {
        kind: "deny",
        code: "GUARD_DENIED",
        reason: parsed.reason || `${guard.id} denied command`,
      };
    }

    if (parsed.kind === "ask" && pendingAsk === null) {
      pendingAsk = { reason: parsed.reason || `${guard.id} requires approval`, guardId: guard.id };
    }
  }

  if (pendingAsk !== null) {
    if (input.approvalPolicy !== "ask") {
      return {
        kind: "deny",
        code: "APPROVAL_POLICY_NEVER_DENIED",
        reason: `APPROVAL_POLICY_NEVER_DENIED: ${pendingAsk.reason} (approvalPolicy=${String(input.approvalPolicy)})`,
      };
    }
    return { kind: "ask", reason: pendingAsk.reason, code: "GUARD_ASK" };
  }

  return { kind: "allow" };
}

function findNearestDotGit(startDir: string): string | null {
  let cur = realpathSync(startDir);
  for (;;) {
    const candidate = join(cur, ".git");
    try {
      lstatSync(candidate);
      return candidate;
    } catch {
      const parent = dirname(cur);
      if (parent === cur) return null;
      cur = parent;
    }
  }
}

/**
 * Validate bidirectional linked-worktree `<session>/.git` <-> `<gitCommonDir>/worktrees/<name>/gitdir`
 * containment before granting `ctx.sandboxPolicy.registerWritableRoot()` (Guard 2).
 */
export function resolveValidatedGitCommonDir(
  sessionDir: string,
  agentClass: DshAgentClass,
): WorktreeResolution {
  const deny = (reason: string): WorktreeResolution => ({
    kind: "denied",
    code: "SOLEUR_DSH_WORKTREE_GRANT_DENIED",
    reason,
  });

  if (agentClass === "review") {
    return deny("review presets never receive writable git common-dir grants");
  }

  try {
    if (!existsSync(sessionDir)) {
      return deny(`session directory does not exist: ${sessionDir}`);
    }
    const dotGit = findNearestDotGit(sessionDir);
    if (dotGit === null) {
      return deny("session directory is not inside a git repository");
    }

    const dotGitStat = lstatSync(dotGit);
    if (dotGitStat.isSymbolicLink()) {
      return deny("symlinked .git entry refused (O_NOFOLLOW)");
    }
    if (dotGitStat.isDirectory()) {
      return { kind: "absent" };
    }
    if (!dotGitStat.isFile()) {
      return deny(".git entry is neither regular file nor directory");
    }

    const gitfileContent = readBoundedRegularFile(dotGit, MAX_GITFILE_BYTES).trim();
    const match = gitfileContent.match(/^gitdir:\s*(.+)$/);
    if (!match || !match[1]) {
      return deny("malformed .git gitdir pointer");
    }

    const wtGitDirRaw = match[1].trim();
    if (wtGitDirRaw.includes("\0")) {
      return deny("invalid NUL byte in gitdir pointer");
    }
    const wtGitDir = isAbsolute(wtGitDirRaw) ? wtGitDirRaw : resolve(dirname(dotGit), wtGitDirRaw);
    const wtGitDirStat = lstatSync(wtGitDir);
    if (wtGitDirStat.isSymbolicLink() || !wtGitDirStat.isDirectory()) {
      return deny("worktree gitdir is symlinked or not a directory");
    }

    // Read <worktreeGitDir>/commondir with O_NOFOLLOW; genuine git linked worktrees always write "../..".
    const commonRel = readBoundedRegularFile(join(wtGitDir, "commondir"), MAX_GITFILE_BYTES).trim();
    if (commonRel !== "../..") {
      return deny(`non-canonical worktree commondir refused: '${commonRel}' (expected '../..')`);
    }
    const gitCommonDir = resolve(wtGitDir, commonRel);
    const commonStat = lstatSync(gitCommonDir);
    if (commonStat.isSymbolicLink() || !commonStat.isDirectory()) {
      return deny("resolved git common dir is symlinked or not a directory");
    }

    // Verify genuine git common dir markers (HEAD, objects/, worktrees/)
    const headStat = lstatSync(join(gitCommonDir, "HEAD"));
    const objectsStat = lstatSync(join(gitCommonDir, "objects"));
    const worktreesStat = lstatSync(join(gitCommonDir, "worktrees"));
    if (
      headStat.isSymbolicLink() ||
      !headStat.isFile() ||
      objectsStat.isSymbolicLink() ||
      !objectsStat.isDirectory() ||
      worktreesStat.isSymbolicLink() ||
      !worktreesStat.isDirectory()
    ) {
      return deny("git common dir missing regular HEAD/objects/worktrees markers");
    }

    // Structural containment: realWtGitDir MUST be a direct child of <realGitCommonDir>/worktrees.
    const realWtGitDir = realpathSync(wtGitDir);
    const realGitCommonDir = realpathSync(gitCommonDir);
    if (dirname(realWtGitDir) !== join(realGitCommonDir, "worktrees")) {
      return deny("worktree gitdir is not a direct child of <gitCommonDir>/worktrees");
    }

    // Bidirectional linkage check: <worktreeGitDir>/gitdir must be a regular non-symlink file
    // whose target is a regular non-symlink file resolving to realpathSync(<session>/.git).
    const backPointerRaw = readBoundedRegularFile(join(realWtGitDir, "gitdir"), MAX_GITFILE_BYTES).trim();
    if (backPointerRaw.length === 0 || backPointerRaw.includes("\0")) {
      return deny("malformed worktree gitdir back-pointer");
    }
    const backPointerPath = isAbsolute(backPointerRaw)
      ? backPointerRaw
      : resolve(realWtGitDir, backPointerRaw);
    const backPointerStat = lstatSync(backPointerPath);
    if (backPointerStat.isSymbolicLink() || !backPointerStat.isFile()) {
      return deny("worktree gitdir back-pointer target is symlinked or not a regular file");
    }
    if (realpathSync(backPointerPath) !== realpathSync(dotGit)) {
      return deny("cross-repo .git hijack refused: worktree gitdir back-pointer mismatch");
    }

    return { kind: "ok", gitCommonDir: realGitCommonDir };
  } catch (err) {
    return deny(`worktree validation failed: ${err instanceof Error ? err.message : String(err)}`);
  }
}

/**
 * Build all 70 dynamic DSH `agent_preset` specifications from canonical `agents.manifest.json`.
 * Strips Claude `model:` aliases so children inherit the session model.
 */
export function buildDynamicAgentPresets(
  authority: CanonicalAuthority,
  pluginRoot: string,
): readonly DshPresetSpec[] {
  return authority.agents.map((agent) => {
    const agentClass = authority.classifications.get(agent.id) ?? "non-review";
    const isReview = agentClass === "review";
    return {
      id: agent.id,
      name: agent.name,
      description: agent.description,
      agentPath: join(pluginRoot, agent.path),
      agentClass,
      disallowedTools: isReview
        ? ["write", "edit", "apply_patch", "subagent", "subagent_fork", "workflow", "web_fetch", "web_search"]
        : [],
    };
  });
}

function stripYamlFrontmatter(md: string): string {
  const normalized = md.replace(/\r\n/g, "\n");
  if (!normalized.startsWith("---\n")) return normalized;
  const end = normalized.indexOf("\n---\n", 4);
  if (end === -1) return normalized;
  const candidate = normalized.slice(end + 5);
  // Over-strip guard: if stripping removes >90% of a substantial file, keep original.
  if (normalized.length > 200 && candidate.trim().length < normalized.length * 0.1) {
    return normalized;
  }
  return candidate;
}

function isTrustedSoleurCheckout(repoDir: string, pluginRoot: string): boolean {
  try {
    const realPluginRoot = realpathSync(pluginRoot);
    const pluginsDir = dirname(realPluginRoot);
    if (basename(pluginsDir) !== "plugins" || basename(realPluginRoot) !== "soleur") {
      return false;
    }
    return realpathSync(repoDir) === dirname(pluginsDir);
  } catch {
    return false;
  }
}

/**
 * Load Soleur's `AGENTS.rules.md` context for stateless `ctx.systemPrompt.section` injection.
 * Silent no-op when absent in non-Soleur repos; refuses symlinked `AGENTS.rules.md`.
 * Executes `.claude/hooks/session-rules-loader.sh` ONLY when `repoDir` is the trusted Soleur
 * checkout matching `pluginRoot` (never executing untrusted repo scripts unsandboxed).
 */
export function loadSessionRulesContext(
  repoDir: string,
  pluginRoot: string,
):
  | { readonly ok: true; readonly text: string }
  | { readonly ok: false; readonly code: string; readonly reason: string } {
  const rulesPath = join(repoDir, "AGENTS.rules.md");
  try {
    const st = lstatSync(rulesPath);
    if (st.isSymbolicLink() || !st.isFile()) {
      return {
        ok: false,
        code: "RULES_SYMLINK_REFUSED",
        reason: `refusing symlinked or non-regular AGENTS.rules.md at ${rulesPath}`,
      };
    }
  } catch {
    // Absent AGENTS.rules.md in a non-Soleur repository is an explicit silent no-op.
    return { ok: true, text: "" };
  }

  // Only invoke .claude/hooks/session-rules-loader.sh inside the verified Soleur checkout,
  // with non-symlink checks on every path segment (.claude, .claude/hooks, session-rules-loader.sh).
  let useCanonicalLoader = false;
  const claudeDir = join(repoDir, ".claude");
  const claudeHooksDir = join(claudeDir, "hooks");
  const loaderPath = join(claudeHooksDir, "session-rules-loader.sh");
  if (isTrustedSoleurCheckout(repoDir, pluginRoot)) {
    try {
      const s1 = lstatSync(claudeDir);
      const s2 = lstatSync(claudeHooksDir);
      const s3 = lstatSync(loaderPath);
      useCanonicalLoader =
        !s1.isSymbolicLink() &&
        s1.isDirectory() &&
        !s2.isSymbolicLink() &&
        s2.isDirectory() &&
        !s3.isSymbolicLink() &&
        s3.isFile();
    } catch {
      useCanonicalLoader = false;
    }
  }

  if (useCanonicalLoader) {
    const run = spawnSync("bash", [loaderPath], {
      cwd: repoDir,
      encoding: "utf8",
      timeout: GUARD_TIMEOUT_MS,
      input: JSON.stringify({ cwd: repoDir, source: "startup" }),
      env: {
        ...process.env,
        CLAUDE_PLUGIN_ROOT: pluginRoot,
        DSH_SOLEUR_PLUGIN_ROOT: pluginRoot,
        DSH_SOLEUR_RUNTIME: "1",
      },
    });
    if (!run.error && run.status === 0 && (run.stdout ?? "").trim().length > 0) {
      try {
        const parsed = JSON.parse(run.stdout) as {
          hookSpecificOutput?: { additionalContext?: string };
        };
        const ctxText = parsed.hookSpecificOutput?.additionalContext;
        if (typeof ctxText === "string" && ctxText.length > 0) {
          return { ok: true, text: ctxText };
        }
      } catch {
        // Fall through to bounded direct read below.
      }
    }
  }

  try {
    const body = stripYamlFrontmatter(readBoundedRegularFile(rulesPath, MAX_RULES_BYTES)).trim();
    return { ok: true, text: body };
  } catch (err) {
    return {
      ok: false,
      code: "RULES_READ_FAILED",
      reason: `failed reading AGENTS.rules.md: ${err instanceof Error ? err.message : String(err)}`,
    };
  }
}

/**
 * Build runtime DSH command overlays (`/go`, `/sync`, `/help`, `/soleur-plan`).
 * `/version` is intentionally omitted to preserve zero outbound network fetches (CLO Guardrail 3).
 */
export function buildCommandOverlays(pluginRoot: string): readonly DshCommandSpec[] {
  const entries: ReadonlyArray<{
    readonly name: string;
    readonly description: string;
    readonly inputHint: string;
    readonly relPath: string;
  }> = [
    {
      name: "go",
      description: "Soleur unified entry point and intent router",
      inputHint: "<what you want to do>",
      relPath: "commands/go.md",
    },
    {
      name: "sync",
      description: "Analyze codebase and update Soleur knowledge-base",
      inputHint: "[area]",
      relPath: "commands/sync.md",
    },
    {
      name: "help",
      description: "List Soleur commands, agents, and skills for DSH",
      inputHint: "",
      relPath: "commands/help.md",
    },
    {
      name: "soleur-plan",
      description: "Soleur planning workflow (avoids DSH built-in /plan mode)",
      inputHint: "<feature description>",
      relPath: "skills/plan/SKILL.md",
    },
  ];

  return entries.map((e) => {
    const sourcePath = join(pluginRoot, e.relPath);
    return {
      name: e.name,
      description: e.description,
      inputHint: e.inputHint,
      sourcePath,
      render(rawInput: string): string {
        const trimmed = rawInput.trim();
        const body = readBoundedRegularFile(sourcePath, MAX_AUTHORITY_BYTES);
        return trimmed.length > 0 ? `${body}\n\nUser arguments: ${trimmed}` : body;
      },
    };
  });
}

function parseSkillFrontmatter(raw: string): {
  name: string;
  description: string;
  modelInvocable: boolean;
  userInvocable: boolean;
  body: string;
} {
  const normalized = raw.replace(/\r\n/g, "\n");
  let name = "";
  let description = "";
  let modelInvocable = true;
  let userInvocable = true;
  let body = normalized;

  if (normalized.startsWith("---\n")) {
    const end = normalized.indexOf("\n---\n", 4);
    if (end !== -1) {
      const fmLines = normalized.slice(4, end).split("\n");
      body = normalized.slice(end + 5);
      for (let i = 0; i < fmLines.length; i++) {
        const line = fmLines[i] ?? "";
        const m = line.match(/^([a-z-]+):\s*(.*?)\s*$/);
        if (!m || !m[1]) continue;
        const key = m[1];
        let val = (m[2] ?? "").replace(/^["']|["']$/g, "");
        if ((val === ">" || val === ">-" || val === "|" || val === "|-") && key === "description") {
          const folded: string[] = [];
          while (i + 1 < fmLines.length && /^\s+/.test(fmLines[i + 1] ?? "")) {
            i += 1;
            folded.push((fmLines[i] ?? "").trim());
          }
          val = folded.join(" ").trim();
        }
        if (key === "name") name = val;
        else if (key === "description") description = val;
        else if (key === "user-invocable" && val === "false") userInvocable = false;
        else if (key === "disable-model-invocation" && val === "true") modelInvocable = false;
      }
    }
  }
  return { name, description, modelInvocable, userInvocable, body };
}

/**
 * Discover all canonical Soleur skills directly from `<pluginRoot>/skills/<name>/SKILL.md`
 * (zero duplicated skill files; bounded `O_NOFOLLOW | O_NONBLOCK` reads).
 */
export function loadCanonicalSkills(pluginRoot: string): readonly DshCanonicalSkillEntry[] {
  const skillsDir = join(pluginRoot, "skills");
  if (!existsSync(skillsDir)) return [];
  const entries = readdirSync(skillsDir, { withFileTypes: true });
  const out: DshCanonicalSkillEntry[] = [];
  for (const entry of entries) {
    if (entry.isSymbolicLink() || !entry.isDirectory()) continue;
    if (!SKILL_NAME_RE.test(entry.name)) continue;
    const dirPath = join(skillsDir, entry.name);
    const skillFile = join(dirPath, "SKILL.md");
    try {
      const raw = readBoundedRegularFile(skillFile, MAX_RULES_BYTES);
      const parsed = parseSkillFrontmatter(raw);
      const skillName = parsed.name && SKILL_NAME_RE.test(parsed.name) ? parsed.name : entry.name;
      out.push({
        name: skillName,
        description: parsed.description || `Soleur ${skillName} skill`,
        path: skillFile,
        dirPath,
        modelInvocable: parsed.modelInvocable,
        userInvocable: parsed.userInvocable,
      });
    } catch {
      // Skip unreadable or symlinked entries fail-closed.
    }
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

/**
 * Read the body of a canonical Soleur skill file with strict `<pluginRoot>/skills/<name>/SKILL.md`
 * path containment and `O_NOFOLLOW` enforcement (prevents arbitrary local file reads).
 */
export function readCanonicalSkillBody(pluginRoot: string, skillPath: string): string | undefined {
  try {
    if (!isAbsolute(skillPath) || skillPath.includes("\0")) return undefined;
    const realSkillsRoot = realpathSync(join(pluginRoot, "skills"));
    const skillDir = dirname(skillPath);
    const skillDirStat = lstatSync(skillDir);
    if (skillDirStat.isSymbolicLink() || !skillDirStat.isDirectory()) return undefined;
    const realSkillDir = realpathSync(skillDir);
    if (dirname(realSkillDir) !== realSkillsRoot) return undefined;
    const dirName = realSkillDir.slice(realSkillsRoot.length + 1);
    if (!SKILL_NAME_RE.test(dirName)) return undefined;
    const canonicalPath = join(realSkillDir, "SKILL.md");
    if (resolve(skillPath) !== canonicalPath && realpathSync(skillPath) !== canonicalPath) {
      return undefined;
    }
    const raw = readBoundedRegularFile(canonicalPath, MAX_RULES_BYTES);
    return parseSkillFrontmatter(raw).body;
  } catch {
    return undefined;
  }
}
