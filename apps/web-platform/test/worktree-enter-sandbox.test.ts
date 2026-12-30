// #14551 (ADR-099 addendum): starting feature work in a hosted session, through the REAL CLI, the production options and our bwrap shim.
//
// From CLI 2.1.323 on the sandbox keeps `.git/worktrees` read-only, so `git worktree add` fails and git can commit only in a worktree
// that the session has entered. The session here does what worktree-manager.sh prints, step by step, so a wrong step in that text
// fails the test. Older CLIs create the worktree directly; the script must see the difference itself.

import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { query, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";

import { buildAgentQueryOptions } from "@/server/agent-runner-query-options";
import { startAnthropicStub } from "./helpers/anthropic-stub";
import { BwrapLog, realSandboxReady } from "./helpers/bwrap-log";
import { pointCliAtStub, scrubAmbientCliEnv } from "./helpers/hermetic-cli-env";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PLUGIN = join(APP_ROOT, "..", "..", "plugins", "soleur");
const MANAGER = `bash ${PLUGIN}/skills/git-worktree/scripts/worktree-manager.sh --yes`;
const DECOY = "decoy-api-key-sentinel";
const SANDBOX_OK = realSandboxReady("worktree-enter-sandbox");

type Call = { name: string; input: Record<string, unknown> };
type Step = Call | ((results: string[]) => Call);
const bash = (command: string): Call => ({ name: "Bash", input: { command, description: "step" } });
const enter = (json: string): Call => ({ name: "EnterWorktree", input: JSON.parse(json) as Record<string, unknown> });
const printed = (text: string, re: RegExp): string => {
  const m = re.exec(text);
  if (!m) throw new Error(`the CLI output has no ${re}: ${text.slice(-600)}`);
  return m[1];
};

// The steps that worktree-manager.sh prints, taken from its text.
const ENTER = "SOLEUR_WORKTREE_ENTER_REQUIRED";
const exitFirst = (text: string): Call => ({
  name: "ExitWorktree",
  input: JSON.parse(printed(text, /If this session already works in a worktree, call ExitWorktree with (\{.+?\}) first\./)) as Record<string, unknown>,
});
const goToRoot = (text: string) => bash(printed(text, /2\. In Bash, go to the workspace root: (cd .+)/));
const enterPrinted = (text: string) => enter(printed(text, /3\. Call the EnterWorktree tool with (\{.+\})/));
const adoptPrinted = (text: string) => bash(printed(text, /4\. In Bash: (bash .+ adopt .+)/));

describe.skipIf(!SANDBOX_OK)("feature work in a hosted session (#14551)", () => {
  let root: string;
  let ws: string;
  let home: string;
  let log: BwrapLog;
  const git = (cwd: string, ...args: string[]) => execFileSync("git", args, { cwd, encoding: "utf8" }).trim();

  beforeAll(() => {
    root = realpathSync(mkdtempSync(join(tmpdir(), "wt-enter-")));
    home = realpathSync(mkdtempSync(join(tmpdir(), "wt-enter-home-")));
    ws = join(root, "00000000-0000-4000-8000-000000000001");
    mkdirSync(ws);
    log = new BwrapLog();
    scrubAmbientCliEnv();
    for (const name of Object.keys(process.env)) if (name.startsWith("GIT_")) vi.stubEnv(name, undefined);
    vi.stubEnv("GIT_CONFIG_GLOBAL", "/dev/null");
    vi.stubEnv("GIT_CONFIG_SYSTEM", "/dev/null");
    vi.stubEnv("WORKSPACES_ROOT", root);
    vi.stubEnv("C4_RENDER_STAGING_ROOT", `${root}-c4-staging`);

    git(ws, "init", "-q", "-b", "main");
    git(ws, "config", "user.name", "Owner");
    git(ws, "config", "user.email", "owner@example.invalid");
    writeFileSync(join(ws, ".gitignore"), ".worktrees\n.origin.git\n");
    git(ws, "add", ".");
    git(ws, "commit", "-qm", "one");
    git(ws, "init", "-q", "--bare", "-b", "main", join(ws, ".origin.git"));
    git(ws, "remote", "add", "origin", join(ws, ".origin.git"));
    git(ws, "push", "-q", "origin", "main");
    git(ws, "worktree", "add", "-q", ".worktrees/pre", "-b", "pre");
    writeFileSync(join(ws, ".worktrees", "pre", "unsaved.txt"), "unsaved\n");
  });

  afterAll(() => {
    vi.unstubAllEnvs();
    log?.dispose();
    for (const dir of [root, root && `${root}-c4-staging`, home]) {
      if (dir) rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
    }
  });

  /** One session that makes the scripted calls in order. Returns its tool results, what the hooks added, and the CLI version. */
  async function session(steps: Step[]): Promise<{ results: string[]; sent: string; patch: number }> {
    const stub = await startAnthropicStub("", {
      script: (results) => {
        const step = steps[results.length];
        return typeof step === "function" ? step(results) : step;
      },
    });
    const abort = new AbortController();
    try {
      pointCliAtStub(stub.port, home, DECOY);
      const options = buildAgentQueryOptions({
        workspacePath: ws,
        workspaceId: "00000000-0000-4000-8000-000000000001",
        pluginPath: PLUGIN,
        mode: { persona: "command_center", runRepoLifecycle: true, cwdSource: "workspace", sandboxWrite: "workspace" },
        credential: { value: DECOY, scheme: "api_key" },
        serviceTokens: {},
        systemPrompt: "Do the steps.",
        mcpServers: {},
        maxTurns: 40,
        maxBudgetUsd: 1000,
        canUseTool: async (_name, input) => ({ behavior: "allow", updatedInput: input }),
      } as Parameters<typeof buildAgentQueryOptions>[0]);
      options.abortController = abort;
      options.env = {
        ...options.env,
        HOME: home,
        ANTHROPIC_BASE_URL: `http://127.0.0.1:${stub.port}`,
        SOLEUR_BWRAP_REAL: "/usr/bin/bwrap",
        SOLEUR_TEST_BWRAP_LOG: log.dir,
      };
      let finish = () => {};
      const finished = new Promise<void>((resolve) => (finish = resolve));
      async function* input(): AsyncGenerator<SDKUserMessage> {
        yield { type: "user", message: { role: "user", content: "start" }, parent_tool_use_id: null, session_id: "" };
        await finished; // hooks and permission calls need the input stream open
      }
      const results: string[] = [];
      let patch = 0;
      for await (const msg of query({ prompt: input(), options })) {
        if (msg.type === "system" && msg.subtype === "init") patch = Number(msg.claude_code_version.split(".")[2]);
        if (msg.type === "user" && Array.isArray(msg.message.content)) {
          for (const b of msg.message.content) {
            if (b.type === "tool_result") results.push(typeof b.content === "string" ? b.content : JSON.stringify(b.content));
          }
        }
        if (msg.type === "result") {
          finish();
          break;
        }
      }
      return { results, sent: JSON.stringify(stub.recorded().at(-1)?.body?.messages ?? []), patch };
    } finally {
      abort.abort();
      await stub.close();
    }
  }

  const commit = (name: string) => bash(`echo ${name} > ${name}; git add ${name} && git commit -qm ${name} && git push -q origin HEAD; echo "rc=$?"`);

  it("create, enter, adopt, commit and push land on the feature branch, and main stays as it was", async () => {
    let create = "";
    const readOnly = () => create.includes(ENTER);
    const { results, patch } = await session([
      bash(`${MANAGER} --no-install create feat-x 2>&1; echo "rc=$?"`),
      ([first]) => {
        create = first;
        return readOnly() ? goToRoot(create) : bash("cd .worktrees/feat-x");
      },
      () => (readOnly() ? enterPrinted(create) : bash("true")),
      () => (readOnly() ? adoptPrinted(create) : bash("true")),
      commit("a1"),
      { name: "ExitWorktree", input: { action: "remove" } },
      bash("git branch --show-current"),
    ]);

    log.expectRan("worktree-manager.sh");
    expect(create, "the script must not need /dev/fd: the sandbox's /proc is empty").not.toContain("/dev/fd");
    expect(readOnly(), `CLI patch ${patch}: ${create.slice(-600)}`).toBe(patch >= 323);
    expect(create).toContain(readOnly() ? "rc=75" : "rc=0");
    expect(results[4]).toContain("rc=0");
    expect(results.at(-1)).toContain("feat-x");
    expect(git(ws, "log", "--format=%s %an", "-1", "origin/feat-x")).toBe("a1 Owner");
    expect(git(ws, "log", "--format=%s", "main")).toBe("one");
    expect(git(ws, "log", "--format=%s", "origin/main")).toBe("one");
    expect(existsSync(join(ws, readOnly() ? ".claude/worktrees" : ".worktrees", "feat-x", "a1")), "`remove` must keep the files").toBe(true);
    expect(git(ws, "status", "--porcelain", "--untracked-files=no"), "the main checkout stays clean").toBe("");
    expect(git(ws, "check-ignore", ".claude/worktrees/feat-x/a1")).toContain("a1");
  }, 180_000);

  it("a new session continues an older worktree with unsaved work", async () => {
    const { results, sent, patch } = await session([
      bash("cd .worktrees/pre && git add unsaved.txt && git commit -qm pre1; echo done"),
      ([first]) => bash(first.includes("Read-only file system") ? `cd ${JSON.stringify(ws)}` : "true"),
      ([first]) => (first.includes("Read-only file system") ? enter(JSON.stringify({ path: join(ws, ".worktrees", "pre") })) : bash("true")),
      ([first]) => bash(first.includes("Read-only file system") ? "git add unsaved.txt && git commit -qm pre1; echo done" : "true"),
    ]);

    log.expectRan("git add unsaved.txt");
    expect(results[0].includes("Read-only file system"), `CLI patch ${patch}: ${results[0]}`).toBe(patch >= 323);
    if (patch >= 323) {
      // The hint names the tool and the path the steps above used, and sends the shell to the root first.
      expect(sent).toContain("git can commit only in a worktree that the session has entered");
      expect(sent).toContain(join(ws, ".worktrees", "pre"));
    }
    expect(git(ws, "log", "--format=%s", "-1", "pre")).toBe("pre1");
    expect(readFileSync(join(ws, ".worktrees", "pre", "unsaved.txt"), "utf8")).toBe("unsaved\n");
  }, 180_000);

  // One session, twice into a worktree: the second hand-over starts inside the first one.
  it.each([
    { second: "create feat-z", branch: "feat-z", dir: ".claude/worktrees/feat-z" },
    { second: "switch older", branch: "older", dir: ".worktrees/older" },
  ])("after one worktree, the printed steps lead to the next: $second", async ({ second, branch, dir }) => {
    const first = `first-${branch}`;
    if (branch === "older") git(ws, "worktree", "add", "-q", dir, "-b", branch);
    const command = bash(`${MANAGER} --no-install ${second} 2>&1; echo "rc=$?"`);
    let hosted = false;
    const step = (next: (results: string[]) => Call): Step => (results) => (hosted ? next(results) : bash("true"));
    const { results, patch } = await session([
      bash(`${MANAGER} --no-install create ${first} 2>&1; echo "rc=$?"`),
      ([create]) => {
        hosted = create.includes(ENTER);
        return hosted ? goToRoot(create) : bash("true");
      },
      step(([create]) => enterPrinted(create)),
      step(([create]) => adoptPrinted(create)),
      command, // 4: from inside the first worktree
      step((r) => exitFirst(r[4])),
      command, // 6: from the main checkout
      step((r) => goToRoot(r[6])),
      step((r) => enterPrinted(r[6])),
      step((r) => (branch === "feat-z" ? adoptPrinted(r[6]) : bash("true"))),
      (r) => (r[6].includes(ENTER) ? commit(branch) : bash(`cd ${ws}/.worktrees/${branch} && echo ${branch} > ${branch} && git add ${branch} && git commit -qm ${branch} && git push -q origin HEAD; echo "rc=$?"`)),
    ]);

    log.expectRan(second);
    expect(hosted, `CLI patch ${patch}: ${results[0].slice(-600)}`).toBe(patch >= 323);
    if (hosted) expect(results[6], results[6].slice(-600)).toContain("rc=75");
    expect(results.at(-1), results.slice(4).join("\n---\n").slice(-3000)).toContain("rc=0");
    expect(git(ws, "log", "--format=%s", "-1", `origin/${branch}`)).toBe(branch);
    expect(existsSync(join(ws, hosted ? dir : `.worktrees/${branch}`, branch))).toBe(true);
    expect(git(ws, "log", "--format=%s", "main")).toBe("one");
  }, 180_000);

  // The hook sees the shell's current directory, so a `cd` counts in both directions.
  it("a new worktree is made from the workspace root only", async () => {
    mkdirSync(join(ws, "sub"));
    const { results } = await session([
      bash("cd sub && pwd"),
      enter('{"name":"from-sub"}'),
      bash(`cd ${JSON.stringify(ws)}`),
      enter('{"name":"from-root"}'),
      bash("git branch --show-current"),
    ]);
    expect(results[0]).toContain(join(ws, "sub"));
    expect(results[1]).toContain("only from the workspace root");
    expect(existsSync(join(ws, ".claude", "worktrees", "from-sub"))).toBe(false);
    expect(results[4], results.join("\n---\n").slice(-1500)).toContain("worktree-from-root");
  }, 120_000);

  it("a worktree outside the workspace is refused", async () => {
    const outside = join(root, "outside");
    git(ws, "worktree", "add", "-q", outside, "-b", "outside");
    const { results } = await session([enter(JSON.stringify({ path: outside }))]);
    expect(results[0]).toContain("EnterWorktree accepts only the absolute path of an existing worktree of this workspace");
  }, 120_000);
});
