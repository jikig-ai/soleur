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
import { kernelRealpathOfTargetSync, kernelRealpathSync } from "./kernel-realpath.mjs";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import { logPermissionDecision } from "./permission-log";

const log = createChildLogger("worktree-tools");

export const WORKTREE_TOOLS: readonly string[] = ["EnterWorktree", "ExitWorktree"];

/** Where worktrees live below a workspace: `worktree-manager.sh` uses the first, the built-in tool the second. */
const WORKTREE_PARENTS = [".worktrees", path.join(".claude", "worktrees")];

export type WorktreeToolDecision = { behavior: "allow" } | { behavior: "deny"; reason: string; message: string };

// As in worktree-manager.sh. The tool also takes a slash, but then the name is not one directory in .claude/worktrees.
const WORKTREE_NAME_RE = /^[A-Za-z0-9._-]{1,64}$/;

const deny = (reason: string, message: string): WorktreeToolDecision => ({ behavior: "deny", reason, message });

// Longer than any path (PATH_MAX is 4096), so no real pointer is cut.
const MAX_POINTER_BYTES = 8192;

/**
 * Text of a small regular file, or null. The agent can write some of these files, and this runs in the server process, which every
 * session on the host shares. One open, then only the handle, so what is checked is what is read: a symlink fails the open, a pipe
 * cannot block it, and a huge file is not read.
 */
function readPointerFile(file: string): string | null {
  const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
  try {
    if (!fs.fstatSync(fd).isFile()) return null;
    const buf = Buffer.alloc(MAX_POINTER_BYTES + 1);
    const length = fs.readSync(fd, buf, 0, buf.length, 0);
    return length > MAX_POINTER_BYTES ? null : buf.toString("utf8", 0, length);
  } finally {
    fs.closeSync(fd);
  }
}

/**
 * `candidate` when it is a registered worktree of this workspace, else null.
 *
 * Registered means that both sides agree: the worktree names an admin directory in the workspace's own `.git/worktrees`, and that
 * directory names the worktree and the workspace's repository. The agent can write the first file, and in a worktree that it has
 * entered also the others. So nothing in them is resolved: each text must be exactly the one that `git worktree add` writes, and
 * `candidate` must be its own real path, because the tool gets the text that we checked and not our reading of it.
 */
export function registeredWorktree(candidate: string, workspacePath: string): string | null {
  try {
    const workspace = kernelRealpathSync(workspacePath);
    if (kernelRealpathSync(candidate) !== candidate) return null;
    if (!WORKTREE_PARENTS.some((parent) => path.dirname(candidate) === path.join(workspace, parent))) return null;
    const pointer = /^gitdir: (.+)\n$/.exec(readPointerFile(path.join(candidate, ".git")) ?? "");
    if (!pointer) return null;
    const admin = path.join(workspace, ".git", "worktrees", path.basename(pointer[1]));
    if (pointer[1] !== admin || kernelRealpathSync(admin) !== admin) return null;
    if (readPointerFile(path.join(admin, "gitdir")) !== `${path.join(candidate, ".git")}\n`) return null;
    return readPointerFile(path.join(admin, "commondir")) === "../..\n" ? candidate : null;
  } catch {
    return null; // missing, unreadable or a symlink loop: not a worktree that we can vouch for
  }
}

/**
 * May the tool make, or enter again, the worktree `.claude/worktrees/<name>`? It enters an existing directory of that name as it is,
 * so that one must be registered. A new one must end up there and not behind a symlink. Without a name the tool picks a new one.
 */
function mayUseName(name: unknown, workspacePath: string): boolean {
  try {
    const parent = path.join(kernelRealpathSync(workspacePath), ".claude", "worktrees");
    if (kernelRealpathOfTargetSync(parent) !== parent) return false;
    if (name === undefined || name === null || name === "") return true;
    if (typeof name !== "string" || !WORKTREE_NAME_RE.test(name) || name === "." || name === "..") return false;
    const target = path.join(parent, name);
    return fs.lstatSync(target, { throwIfNoEntry: false }) === undefined || registeredWorktree(target, workspacePath) !== null;
  } catch {
    return false;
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
  if (input.path === undefined || input.path === null || input.path === "") {
    return mayUseName(input.name, workspacePath)
      ? { behavior: "allow" }
      : deny(
          "worktree-name",
          "EnterWorktree accepts a name of at most 64 letters, digits, dots, dashes and underscores, for a new worktree or for an " +
            "existing one that `git worktree list` shows in .claude/worktrees. If a directory of that name is in the way, use another name. " +
            "If .claude or .claude/worktrees is a symlink, no name works until it is a directory.",
        );
  }
  // Absolute only: the tool resolves a relative path against the session's current directory, which we do not know.
  if (typeof input.path !== "string" || !path.isAbsolute(input.path) || !registeredWorktree(input.path, workspacePath)) {
    return deny(
      "worktree-path",
      "EnterWorktree accepts only the absolute path of an existing worktree of this workspace, as `git worktree list` prints it, " +
        "directly in .worktrees or .claude/worktrees and with an absolute path in its .git file. Any other worktree cannot be entered: " +
        "create one under a new name, run `git merge <its branch>` there and copy its uncommitted files. " +
        'To go back to the main checkout, call ExitWorktree with {"action": "keep"}.',
    );
  }
  return { behavior: "allow" };
}

/**
 * Without a path the tool works in the repository of the session's current directory. `decideWorktreeTool` looks at the workspace's
 * own, so the two must be the same. Only the hook knows the directory.
 */
function outsideRoot(input: PreToolUseHookInput, workspacePath: string): WorktreeToolDecision | null {
  const { path: given } = (input.tool_input ?? {}) as Record<string, unknown>;
  if (input.tool_name !== "EnterWorktree" || (given !== undefined && given !== null && given !== "")) return null;
  try {
    if (kernelRealpathSync(input.cwd) === kernelRealpathSync(workspacePath)) return null;
  } catch {
    // no directory, or one that is gone: refuse like any other
  }
  return deny(
    "worktree-cwd",
    `EnterWorktree makes a new worktree only from the workspace root. Run \`cd ${JSON.stringify(workspacePath)}\` in Bash, then call it again.`,
  );
}

/** Deny-only: an allowed call gets no decision, so that every other check still applies. */
export function createWorktreeToolGuardHook(workspacePath: string): HookCallback {
  return async (input) => {
    const i = input as PreToolUseHookInput;
    const verdict = decideWorktreeTool(i.tool_name, i.tool_input, workspacePath);
    const decision = verdict?.behavior === "allow" ? (outsideRoot(i, workspacePath) ?? verdict) : verdict;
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

const READ_ONLY_MESSAGE = "Read-only file system";
const ADMIN_NAME_RE = /\.git\/worktrees\/([A-Za-z0-9._-]+)/;
// The sandbox puts device files such as .bash_profile and .mcp.json into the session's directory; `git add -A` stops at the first.
const STAND_IN_FILE_RE = /^error: \S+: can only add regular files, symbolic links or git-directories$/m;
const MAX_SCAN_CHARS = 200_000;

/**
 * The admin directory in git's read-only error, or null. git quotes the path or prints it bare, absolute or relative; the reason is
 * on the same line. Two steps instead of one pattern: a pattern for the whole line backtracks quadratically on a long one.
 */
function readOnlyAdminName(text: string): string | null {
  for (const line of text.split("\n")) {
    const match = ADMIN_NAME_RE.exec(line.slice(0, Math.max(0, line.lastIndexOf(READ_ONLY_MESSAGE))));
    if (match) return match[1];
  }
  return null;
}

// EnterWorktree refuses to make a second worktree, and Bash resets a `cd` out of the entered one.
const LEAVE_FIRST = 'If this session already works in a worktree, call ExitWorktree with {"action": "keep"} first.';

/** What to tell the agent after this Bash output, or null. */
export function worktreeEnterHint(output: string, workspacePath: string): string | null {
  const text = output.slice(-MAX_SCAN_CHARS);
  if (STAND_IN_FILE_RE.test(text)) {
    return (
      "The sandbox shows stand-ins for files such as .bash_profile and .mcp.json in this directory, and git cannot add them. " +
      "They are not part of the repository. Stage your own files by name with `git add <path>`, not with `git add -A` or `git add .`."
    );
  }
  const name = readOnlyAdminName(text);
  if (!name) return null;
  const root = JSON.stringify(workspacePath);
  let existing: string | null = null;
  try {
    const gitdir = name === "." || name === ".." ? null : readPointerFile(path.join(workspacePath, ".git", "worktrees", name, "gitdir"));
    if (gitdir) existing = registeredWorktree(path.dirname(gitdir.trim()), workspacePath);
  } catch {
    // no such worktree: the failed command tried to create it
  }
  if (existing) {
    return (
      "This sandbox keeps .git/worktrees read-only, so git can commit only in a worktree that the session has entered. " +
      `${LEAVE_FIRST} ` +
      `Nothing is lost: run \`cd ${root}\` in Bash first, then call EnterWorktree with {"path": ${JSON.stringify(existing)}}, and repeat the git command there.`
    );
  }
  return (
    "This sandbox keeps .git/worktrees read-only, so `git worktree add` and `git worktree remove` cannot work. " +
    `To start another branch: ${LEAVE_FIRST[0].toLowerCase()}${LEAVE_FIRST.slice(1)} Then run the git-worktree skill's worktree-manager.sh from ${root} and follow the steps that it prints. Leave finished worktrees in place.`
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
