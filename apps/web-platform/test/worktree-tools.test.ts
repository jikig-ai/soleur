// #14551 (ADR-099 addendum): which EnterWorktree and ExitWorktree calls a hosted session may make, and the hint after a git command
// that failed on the read-only .git/worktrees. Real git repositories; the real CLI is covered by worktree-enter-sandbox.test.ts.
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import type { HookInput } from "@anthropic-ai/claude-agent-sdk";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("@/server/permission-log", () => ({ logPermissionDecision: vi.fn() }));

import { createCanUseTool, type CanUseToolContext } from "@/server/permission-callback";
import { SUPPORT_EXTRA_DISALLOWED_TOOLS } from "@/server/support-directive";
import {
  createWorktreeEnterHintHook,
  createWorktreeToolGuardHook,
  decideWorktreeTool,
  WORKTREE_TOOLS,
} from "@/server/worktree-tools";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

let base: string;
let ws: string;
let farPath: string;
const at = (...p: string[]) => path.join(ws, ...p);

function git(cwd: string, ...args: string[]) {
  execFileSync("git", args, { cwd, env: gitFixtureEnv(base), stdio: "pipe" });
}
function repo(dir: string) {
  fs.mkdirSync(dir, { recursive: true });
  git(dir, "init", "-q", "-b", "main");
  git(dir, "commit", "-q", "--allow-empty", "-m", "one");
}

beforeAll(() => {
  base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "wt-tools-")));
  ws = path.join(base, "ws");
  repo(ws);
  git(ws, "worktree", "add", "-q", at(".worktrees", "feat-a"), "-b", "feat-a");
  git(ws, "worktree", "add", "-q", at(".claude", "worktrees", "feat-b"), "-b", "worktree-feat-b");
  git(ws, "worktree", "add", "-q", at("elsewhere"), "-b", "elsewhere");
  git(ws, "worktree", "add", "-q", path.join(base, "outside"), "-b", "outside");
  const other = path.join(base, "other");
  repo(other);
  git(other, "worktree", "add", "-q", path.join(other, ".worktrees", "theirs"), "-b", "theirs");
  fs.symlinkSync(path.join(base, "outside"), at(".worktrees", "link-out"));
  fs.symlinkSync(path.join(other, ".worktrees", "theirs"), at(".worktrees", "link-other"));
  fs.mkdirSync(at(".worktrees", "plain"));
  // A directory that borrows the admin directory of a real worktree.
  fs.mkdirSync(at(".worktrees", "forged"));
  fs.copyFileSync(at(".worktrees", "feat-a", ".git"), at(".worktrees", "forged", ".git"));
  // Real worktrees whose `.git` is no longer a plain file: a link to the right pointer, and a pipe that nobody writes to.
  for (const name of ["linked-git", "piped-git"]) {
    git(ws, "worktree", "add", "-q", at(".worktrees", name), "-b", name);
    fs.renameSync(at(".worktrees", name, ".git"), at(".worktrees", name, "pointer"));
  }
  fs.symlinkSync("pointer", at(".worktrees", "linked-git", ".git"));
  execFileSync("mkfifo", [at(".worktrees", "piped-git", ".git")], { env: gitFixtureEnv(base) });
  // A directory whose admin directory points back at it, but is not one of git's.
  fs.mkdirSync(at("own-admin"));
  fs.mkdirSync(at(".worktrees", "own-admin"));
  fs.writeFileSync(at("own-admin", "gitdir"), `${at(".worktrees", "own-admin", ".git")}\n`);
  fs.writeFileSync(at(".worktrees", "own-admin", ".git"), `gitdir: ${at("own-admin")}\n`);
  // A real worktree whose pointer is correct, but far longer than any path.
  git(ws, "worktree", "add", "-q", at(".worktrees", "long-git"), "-b", "long-git");
  fs.writeFileSync(at(".worktrees", "long-git", ".git"), `gitdir: ${at(".git", "worktrees")}${"/.".repeat(20_000)}/long-git\n`);
  // Two chains of 30 symlinks each: more than the 40 that the kernel follows in one path, so git cannot use such a path either.
  const chain = (dir: string, name: string, target: string) => {
    for (let i = 0; i < 30; i++) fs.symlinkSync(i === 0 ? target : `${name}${i - 1}`, path.join(dir, `${name}${i}`));
    return `${name}29`;
  };
  const far = (dir: string) => {
    const [parent, name] = [path.dirname(dir), path.basename(dir)];
    return at(chain(ws, `${name}-parent`, parent), chain(parent, `${name}-link`, name));
  };
  farPath = far(at(".worktrees", "feat-a"));
  git(ws, "worktree", "add", "-q", at(".worktrees", "far-git"), "-b", "far-git");
  // Correct in substance, but not the text that git writes.
  fs.symlinkSync("feat-a", at(".worktrees", "link-in"));
  git(ws, "worktree", "add", "-q", at(".worktrees", "relative-git"), "-b", "relative-git");
  fs.writeFileSync(at(".worktrees", "relative-git", ".git"), "gitdir: ../../.git/worktrees/relative-git\n");
  git(ws, "worktree", "add", "-q", at(".worktrees", "relative-back"), "-b", "relative-back");
  fs.writeFileSync(at(".git", "worktrees", "relative-back", "gitdir"), "../../../.worktrees/relative-back/.git\n");
  git(ws, "worktree", "add", "-q", at(".worktrees", "other-common"), "-b", "other-common");
  fs.writeFileSync(at(".git", "worktrees", "other-common", "commondir"), "../../../own-admin\n");
  fs.mkdirSync(at(".claude", "worktrees", "plain"));
  fs.mkdirSync(at(".worktrees", "clone"));
  repo(at(".worktrees", "clone"));
  // Last: these symlinks lie in .git/worktrees, and a `git worktree add` after them sometimes fails on them.
  fs.writeFileSync(at(".worktrees", "far-git", ".git"), `gitdir: ${far(at(".git", "worktrees", "far-git"))}\n`);
});
afterAll(() => fs.rmSync(base, { recursive: true, force: true }));

type Case = [label: string, tool: string, input: () => unknown, want: "allow" | "deny"];
const CASES: Case[] = [
  ["a worktree of worktree-manager.sh", "EnterWorktree", () => ({ path: at(".worktrees", "feat-a") }), "allow"],
  ["a worktree of the built-in tool", "EnterWorktree", () => ({ path: at(".claude", "worktrees", "feat-b") }), "allow"],
  ["a new worktree by name", "EnterWorktree", () => ({ name: "feat-c" }), "allow"],
  ["a new worktree without a name", "EnterWorktree", () => ({}), "allow"],
  ["the name of an existing worktree", "EnterWorktree", () => ({ name: "feat-b" }), "allow"],
  ["the name of an existing directory that is no worktree", "EnterWorktree", () => ({ name: "plain" }), "deny"],
  ["a name with a slash", "EnterWorktree", () => ({ name: "feat/c" }), "deny"],
  ["the name ..", "EnterWorktree", () => ({ name: ".." }), "deny"],
  ["a name that is not a string", "EnterWorktree", () => ({ name: ["feat-c"] }), "deny"],
  ["a symlink to a worktree", "EnterWorktree", () => ({ path: at(".worktrees", "link-in") }), "deny"],
  ["a worktree's path that is not normalised", "EnterWorktree", () => ({ path: `${at(".worktrees", "feat-a")}/` }), "deny"],
  ["a worktree whose .git is relative", "EnterWorktree", () => ({ path: at(".worktrees", "relative-git") }), "deny"],
  ["a worktree whose admin directory names it relatively", "EnterWorktree", () => ({ path: at(".worktrees", "relative-back") }), "deny"],
  ["a worktree with another common directory", "EnterWorktree", () => ({ path: at(".worktrees", "other-common") }), "deny"],
  ["a path outside the workspace", "EnterWorktree", () => ({ path: path.join(base, "outside") }), "deny"],
  ["the same path beside a valid name", "EnterWorktree", () => ({ name: "feat-c", path: path.join(base, "outside") }), "deny"],
  ["a path that leaves with ..", "EnterWorktree", () => ({ path: at(".worktrees", "..", "..", "outside") }), "deny"],
  ["a symlink that leaves", "EnterWorktree", () => ({ path: at(".worktrees", "link-out") }), "deny"],
  ["a symlink into another workspace", "EnterWorktree", () => ({ path: at(".worktrees", "link-other") }), "deny"],
  ["a registered worktree in another place", "EnterWorktree", () => ({ path: at("elsewhere") }), "deny"],
  ["a directory that is no worktree", "EnterWorktree", () => ({ path: at(".worktrees", "plain") }), "deny"],
  ["a forged pointer", "EnterWorktree", () => ({ path: at(".worktrees", "forged") }), "deny"],
  ["an admin directory outside .git/worktrees", "EnterWorktree", () => ({ path: at(".worktrees", "own-admin") }), "deny"],
  ["a worktree whose .git is far too long", "EnterWorktree", () => ({ path: at(".worktrees", "long-git") }), "deny"],
  ["a path through 60 symlinks", "EnterWorktree", () => ({ path: farPath }), "deny"],
  ["a worktree whose .git names a path through 60 symlinks", "EnterWorktree", () => ({ path: at(".worktrees", "far-git") }), "deny"],
  ["a worktree whose .git is a symlink", "EnterWorktree", () => ({ path: at(".worktrees", "linked-git") }), "deny"],
  ["a worktree whose .git is a pipe", "EnterWorktree", () => ({ path: at(".worktrees", "piped-git") }), "deny"],
  ["a repository of its own", "EnterWorktree", () => ({ path: at(".worktrees", "clone") }), "deny"],
  ["a missing directory", "EnterWorktree", () => ({ path: at(".worktrees", "gone") }), "deny"],
  ["the workspace itself", "EnterWorktree", () => ({ path: ws }), "deny"],
  ["a relative path", "EnterWorktree", () => ({ path: ".worktrees/feat-a" }), "deny"],
  ["a path that is not a string", "EnterWorktree", () => ({ path: [at(".worktrees", "feat-a")] }), "deny"],
  ["leaving and keeping", "ExitWorktree", () => ({ action: "keep" }), "allow"],
  ["leaving and removing", "ExitWorktree", () => ({ action: "remove", discard_changes: true }), "deny"],
  ["leaving without an action", "ExitWorktree", () => ({}), "deny"],
  ["leaving with no input", "ExitWorktree", () => null, "deny"],
];

function callback(over: Record<string, unknown> = {}) {
  return createCanUseTool({
    userId: "u", conversationId: "c", leaderId: "cc_router", workspacePath: ws, platformToolNames: [], pluginMcpServerNames: [],
    repoOwner: "", repoName: "", session: { abort: new AbortController(), reviewGateResolvers: new Map(), sessionId: null },
    controllerSignal: new AbortController().signal,
    deps: { abortableReviewGate: vi.fn(), sendToClient: vi.fn(), notifyOfflineUser: vi.fn(), updateConversationStatus: vi.fn() },
    ...over,
  } as unknown as CanUseToolContext);
}
const signal = () => ({ signal: new AbortController().signal });
const opts = { ...signal(), toolUseID: "t", requestId: "r" };

describe("the two worktree tools", () => {
  it.each(CASES)("%s", async (_label, tool, input, want) => {
    const args = input();
    expect(decideWorktreeTool(tool, args, ws)?.behavior).toBe(want);
    // Both enforcement points give the same verdict, and the hook never says "allow".
    expect((await callback()(tool, args as Record<string, unknown>, opts))?.behavior).toBe(want);
    const out = await createWorktreeToolGuardHook(ws)({ hook_event_name: "PreToolUse", tool_name: tool, tool_input: args, cwd: ws } as HookInput, "t", signal());
    if (want === "allow") expect(out).toEqual({ continue: true });
    else expect(out).toMatchObject({ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny" } });
  });

  it("makes no new worktree when .claude/worktrees is somewhere else", () => {
    const own = path.join(base, "linked-parent");
    fs.mkdirSync(path.join(own, ".claude"), { recursive: true });
    expect(decideWorktreeTool("EnterWorktree", { name: "feat-c" }, own)?.behavior).toBe("allow");
    expect(decideWorktreeTool("EnterWorktree", { name: "." }, own)?.behavior).toBe("deny");
    fs.symlinkSync(path.join(base, "other"), path.join(own, ".claude", "worktrees"));
    for (const input of [{ name: "feat-c" }, {}]) expect(decideWorktreeTool("EnterWorktree", input, own)?.behavior).toBe("deny");
  });

  it("makes a new worktree only from the workspace root, because the tool works in the repository of the current directory", async () => {
    const guard = async (cwd: unknown, tool_input: unknown) =>
      createWorktreeToolGuardHook(ws)({ hook_event_name: "PreToolUse", tool_name: "EnterWorktree", tool_input, cwd } as HookInput, "t", signal());
    for (const cwd of [at(".worktrees", "clone"), at(".worktrees", "feat-a"), at("gone"), "", undefined]) {
      for (const input of [{ name: "feat-c" }, { name: "feat-b" }, {}]) {
        const out = (await guard(cwd, input)) as { hookSpecificOutput?: { permissionDecision: string; permissionDecisionReason: string } };
        expect(out.hookSpecificOutput?.permissionDecision).toBe("deny");
        expect(out.hookSpecificOutput?.permissionDecisionReason).toContain(`cd ${JSON.stringify(ws)}`);
      }
    }
    expect(await guard(ws, { name: "feat-c" })).toEqual({ continue: true });
    // Leaving is always called from inside a worktree.
    const leave = { hook_event_name: "PreToolUse", tool_name: "ExitWorktree", tool_input: { action: "keep" }, cwd: at(".worktrees", "feat-a") };
    expect(await createWorktreeToolGuardHook(ws)(leave as unknown as HookInput, "t", signal())).toEqual({ continue: true });
    // A path is absolute and checked as such, so the directory does not matter.
    expect(await guard(at(".worktrees", "clone"), { path: at(".worktrees", "feat-a") })).toEqual({ continue: true });
  });

  it("names a way on in every refusal", () => {
    const message = (input: unknown) => {
      const verdict = decideWorktreeTool("EnterWorktree", input, ws);
      return verdict?.behavior === "deny" ? verdict.message : "";
    };
    // The path that `git worktree list` prints for this one is refused, so the text must not send the agent back to that list only.
    expect(message({ path: at(".worktrees", "relative-git") })).toMatch(/directly in \.worktrees or \.claude\/worktrees.*git merge/);
    expect(message({ path: ws })).toContain("ExitWorktree");
    expect(message({ name: "plain" })).toMatch(/use another name.*symlink/);
  });

  it("leaves every other tool alone", async () => {
    expect(decideWorktreeTool("Bash", { command: "ls" }, ws)).toBeNull();
    expect(await createWorktreeToolGuardHook(ws)({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {} } as HookInput, "t", signal())).toEqual({ continue: true });
  });

  it("the support persona gets neither", async () => {
    for (const tool of WORKTREE_TOOLS) {
      expect(SUPPORT_EXTRA_DISALLOWED_TOOLS).toContain(tool);
      const input = tool === "ExitWorktree" ? { action: "keep" } : { path: at(".worktrees", "feat-a") };
      expect((await callback({ persona: "support" })(tool, input, opts))?.behavior).toBe("deny");
    }
  });
});

describe("the hint after a git command that failed on the read-only directory", () => {
  // The three texts as git 2.x prints them on 2.1.354 (2026-12-23).
  const lock = () => `fatal: Unable to create '${at(".git", "worktrees", "feat-a", "index.lock")}': Read-only file system`;
  const add = "fatal: could not create directory of '.git/worktrees/feat-z': Read-only file system";
  const hint = async (event: "PostToolUse" | "PostToolUseFailure", text: string, tool = "Bash") => {
    const out = await createWorktreeEnterHintHook(ws)(
      { hook_event_name: event, tool_name: tool, tool_input: {}, ...(event === "PostToolUse" ? { tool_response: { stdout: "", stderr: text } } : { error: text }) } as HookInput,
      "t", signal(),
    );
    return (out as { hookSpecificOutput?: { hookEventName: string; additionalContext: string } }).hookSpecificOutput;
  };

  it.each(["PostToolUse", "PostToolUseFailure"] as const)("%s: names the worktree and sends the shell to the root first", async (event) => {
    const out = await hint(event, `Exit code 128\n${lock()}\n`);
    expect(out?.hookEventName).toBe(event);
    expect(out?.additionalContext).toContain(JSON.stringify({ path: at(".worktrees", "feat-a") }).replace(":", ": "));
    // The order in which the steps work: leave the entered worktree, go to the root, enter the other one.
    const steps = ['call ExitWorktree with {"action": "keep"} first', `cd ${JSON.stringify(ws)}`, "EnterWorktree with"];
    for (const step of steps) expect(out!.additionalContext).toContain(step);
    const order = steps.map((step) => out!.additionalContext.indexOf(step));
    expect(order).toEqual([...order].sort((a, b) => a - b));
  });

  it("a worktree that could not be created gets the script instead", async () => {
    const text = (await hint("PostToolUseFailure", add))?.additionalContext;
    expect(text).toContain("worktree-manager.sh");
    // Only to start another branch: a session that failed at something else stays where it works.
    expect(text).toContain('To start another branch: if this session already works in a worktree, call ExitWorktree with {"action": "keep"} first. Then run');
    expect(text).not.toContain("EnterWorktree with");
  });

  // `git add -A` in an entered worktree on 2.1.354, and in the workspace root on both versions (2026-12-23).
  it("`git add -A` that stops at a stand-in file gets: stage by name", async () => {
    const text = (await hint("PostToolUse", "error: .bash_profile: can only add regular files, symbolic links or git-directories\nfatal: adding files failed"))?.additionalContext;
    expect(text).toContain("`git add <path>`");
    expect(text).not.toContain("EnterWorktree");
  });

  it("never names a worktree outside the workspace's two directories", async () => {
    const id = path.basename(fs.readFileSync(path.join(base, "outside", ".git"), "utf8").trim());
    const text = (await hint("PostToolUseFailure", lock().replace("feat-a", id)))?.additionalContext;
    expect(text).not.toContain(path.join(base, "outside"));
  });

  it.each([".", ".."])("does not read outside .git/worktrees for the name %s", async (name) => {
    const decoy = at(".git", "worktrees", name, "gitdir");
    fs.writeFileSync(decoy, `${at(".worktrees", "feat-a", ".git")}\n`);
    try {
      expect((await hint("PostToolUseFailure", lock().replace("feat-a", name)))?.additionalContext).not.toContain("EnterWorktree with");
    } finally {
      fs.rmSync(decoy);
    }
  });

  // A blocking open would stop this process too, so a writer opens the pipe after a while. It can only finish if a reader waits.
  it("does not wait for a pipe in place of the gitdir file", async () => {
    const admin = at(".git", "worktrees", "piped-admin");
    fs.mkdirSync(admin);
    execFileSync("mkfifo", [path.join(admin, "gitdir")], { env: gitFixtureEnv(base) });
    const met = path.join(base, "reader-waited");
    const writer = spawn("sh", ["-c", 'sleep 2; : > "$1"; : > "$2"', "sh", path.join(admin, "gitdir"), met], { env: gitFixtureEnv(base), stdio: "ignore", detached: true });
    try {
      expect((await hint("PostToolUseFailure", lock().replace("feat-a", "piped-admin")))?.additionalContext).toContain("worktree-manager.sh");
      expect(fs.existsSync(met)).toBe(false);
    } finally {
      process.kill(-writer.pid!, "SIGKILL");
      fs.rmSync(admin, { recursive: true });
    }
  });

  it("takes linear time on a long line", async () => {
    const start = performance.now();
    expect(await hint("PostToolUse", `.git/worktrees/${"a".repeat(190_000)}`)).toBeUndefined();
    expect(performance.now() - start).toBeLessThan(3_000); // a few ms; the backtracking pattern took seconds
  });

  it.each([
    ["another read-only path", "touch: cannot touch '/etc/x': Read-only file system"],
    ["another error in the same directory", "fatal: Unable to create '.git/worktrees/feat-a/index.lock': File exists."],
    ["the two halves on different lines", ".git/worktrees/feat-a\nRead-only file system"],
    ["empty output", ""],
  ])("silent on %s", async (_label, text) => expect(await hint("PostToolUseFailure", text)).toBeUndefined());

  it("silent for other tools", async () => expect(await hint("PostToolUse", lock(), "Read")).toBeUndefined());
});
