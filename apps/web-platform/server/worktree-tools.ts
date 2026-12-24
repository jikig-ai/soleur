/**
 * The built-in EnterWorktree and ExitWorktree tools in hosted sessions (#14551, ADR-099 addendum).
 *
 * From CLI 2.1.323 the sandbox keeps `.git/worktrees` read-only: `git worktree add` always fails, and so does a commit in a
 * worktree that the session did not start in or enter. The built-in tools do both from outside the sandbox, so a feature branch
 * needs them. Two parts:
 *
 *   - `decideWorktreeTool`: one verdict, applied in `createCanUseTool` and as a deny-only PreToolUse hook. The hook is needed
 *     because `EnterWorktree({name})` never reaches `canUseTool` (measured on 2.1.354), and a future CLI may do the same with a path.
 *   - `createWorktreeEnterHintHook`: when a Bash call fails on the read-only directory, tell the agent which call helps.
 */
import fs from "node:fs";
import path from "node:path";
import type {
  HookCallback,
  PostToolUseFailureHookInput,
  PostToolUseHookInput,
  PreToolUseHookInput,
} from "@anthropic-ai/claude-agent-sdk";
import { toolResponseToText } from "./git-lock-marker-telemetry";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import { logPermissionDecision } from "./permission-log";

const log = createChildLogger("worktree-tools");

export const WORKTREE_TOOLS: readonly string[] = ["EnterWorktree", "ExitWorktree"];

/** Where worktrees live below a workspace: `worktree-manager.sh` uses the first, the built-in tool the second. */
const WORKTREE_PARENTS = [".worktrees", path.join(".claude", "worktrees")];

export type WorktreeToolDecision = { behavior: "allow" } | { behavior: "deny"; reason: string; message: string };

const deny = (reason: string, message: string): WorktreeToolDecision => ({ behavior: "deny", reason, message });

/** `gitdir: <path>` of a linked worktree's `.git` file, made absolute. Null when it is not one. */
function readGitdirPointer(worktree: string): string | null {
  // The agent can write this file. One open, then only the handle, so what is checked is what is read; a symlink fails the open,
  // and a pipe cannot block it.
  const fd = fs.openSync(path.join(worktree, ".git"), fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
  try {
    if (!fs.fstatSync(fd).isFile()) return null;
    const match = /^gitdir: (.+)\n?$/.exec(fs.readFileSync(fd, "utf8"));
    return match ? path.resolve(worktree, match[1]) : null;
  } finally {
    fs.closeSync(fd);
  }
}

/**
 * The real path of `candidate` when it is a registered worktree of this workspace, else null.
 *
 * Registered means that both sides agree: the worktree names an admin directory in the workspace's own `.git/worktrees`, and that
 * directory names the worktree. The first file is writable by the agent, the second is not (on a CLI with the read-only directory).
 */
export function registeredWorktree(candidate: string, workspacePath: string): string | null {
  try {
    const workspace = fs.realpathSync(workspacePath);
    const real = fs.realpathSync(candidate);
    if (!WORKTREE_PARENTS.some((parent) => path.dirname(real) === path.join(workspace, parent))) return null;
    const pointer = readGitdirPointer(real);
    if (!pointer) return null;
    const admin = fs.realpathSync(pointer);
    if (path.dirname(admin) !== path.join(workspace, ".git", "worktrees")) return null;
    const back = path.resolve(admin, fs.readFileSync(path.join(admin, "gitdir"), "utf8").trim());
    return fs.realpathSync(path.dirname(back)) === real && path.basename(back) === ".git" ? real : null;
  } catch {
    return null; // missing, unreadable or a symlink loop: not a worktree that we can vouch for
  }
}

/** The verdict on one call, or null when the tool is not one of ours. */
export function decideWorktreeTool(toolName: string, toolInput: unknown, workspacePath: string): WorktreeToolDecision | null {
  if (!WORKTREE_TOOLS.includes(toolName)) return null;
  const input = (toolInput !== null && typeof toolInput === "object" ? toolInput : {}) as Record<string, unknown>;
  if (toolName === "ExitWorktree") {
    return input.action === "keep"
      ? { behavior: "allow" }
      : deny("worktree-remove", 'Removing a worktree is not available here. Call ExitWorktree with {"action": "keep"}; its files stay.');
  }
  // Without a path the tool makes a new worktree below the workspace and checks the name itself.
  if (input.path === undefined || input.path === null || input.path === "") return { behavior: "allow" };
  // Absolute only: the tool resolves a relative path against the session's current directory, which we do not know.
  if (typeof input.path !== "string" || !path.isAbsolute(input.path) || !registeredWorktree(input.path, workspacePath)) {
    return deny(
      "worktree-path",
      "EnterWorktree accepts only the absolute path of an existing worktree of this workspace, as `git worktree list` prints it.",
    );
  }
  return { behavior: "allow" };
}

/** Deny-only: an allowed call gets no decision, so that every other check still applies. */
export function createWorktreeToolGuardHook(workspacePath: string): HookCallback {
  return async (input) => {
    const i = input as PreToolUseHookInput;
    const decision = decideWorktreeTool(i.tool_name, i.tool_input, workspacePath);
    if (decision?.behavior !== "deny") return { continue: true };
    logPermissionDecision("worktree-tool-hook", i.tool_name, "deny", decision.reason);
    return {
      hookSpecificOutput: {
        hookEventName: "PreToolUse" as const,
        permissionDecision: "deny" as const,
        permissionDecisionReason: decision.message,
      },
    };
  };
}

// git quotes the path or prints it bare, absolute or relative; the reason is on the same line.
const READ_ONLY_ADMIN_RE = /\.git\/worktrees\/([A-Za-z0-9._-]+)[^\n]*Read-only file system/;
// The sandbox puts device files such as .bash_profile and .mcp.json into the session's directory; `git add -A` stops at the first.
const STAND_IN_FILE_RE = /^error: \S+: can only add regular files, symbolic links or git-directories$/m;
const MAX_SCAN_CHARS = 200_000;

/** What to tell the agent after this Bash output, or null. */
export function worktreeEnterHint(output: string, workspacePath: string): string | null {
  const text = output.slice(-MAX_SCAN_CHARS);
  if (STAND_IN_FILE_RE.test(text)) {
    return (
      "The sandbox shows stand-ins for files such as .bash_profile and .mcp.json in this directory, and git cannot add them. " +
      "They are not part of the repository. Stage your own files by name with `git add <path>`, not with `git add -A` or `git add .`."
    );
  }
  const match = READ_ONLY_ADMIN_RE.exec(text);
  if (!match) return null;
  const root = JSON.stringify(workspacePath);
  let existing: string | null = null;
  try {
    const gitdir = fs.readFileSync(path.join(workspacePath, ".git", "worktrees", match[1], "gitdir"), "utf8").trim();
    existing = registeredWorktree(path.dirname(gitdir), workspacePath);
  } catch {
    // no such worktree: the failed command tried to create it
  }
  if (existing) {
    return (
      "This sandbox keeps .git/worktrees read-only, so git can commit only in a worktree that the session has entered. " +
      `Nothing is lost: run \`cd ${root}\` in Bash first, then call EnterWorktree with {"path": ${JSON.stringify(existing)}}, and repeat the git command there.`
    );
  }
  return (
    "This sandbox keeps .git/worktrees read-only, so `git worktree add` and `git worktree remove` cannot work. " +
    `To start a branch, run the git-worktree skill's worktree-manager.sh from ${root} and follow the steps that it prints. Leave finished worktrees in place.`
  );
}

/** Additive and fail-open. For PostToolUse(Bash) and PostToolUseFailure(Bash): `git commit` in a pipe or a list can exit 0. */
export function createWorktreeEnterHintHook(workspacePath: string): HookCallback {
  return async (input) => {
    try {
      const i = input as PostToolUseHookInput | PostToolUseFailureHookInput;
      if (i.tool_name !== "Bash") return {};
      const failed = i.hook_event_name === "PostToolUseFailure";
      const hint = worktreeEnterHint(failed ? String(i.error ?? "") : toolResponseToText(i.tool_response), workspacePath);
      if (!hint) return {};
      return { hookSpecificOutput: { hookEventName: i.hook_event_name, additionalContext: hint } };
    } catch (err) {
      log.warn({ err, workspacePath }, "worktree hint hook failed (fail-open: no hint)");
      reportSilentFallback(err, { feature: "worktree-tools", op: "hint" });
      return {};
    }
  };
}
