import "./lib/opencode-host-effect-mock";
import { describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync, mkdirSync } from "fs";
import { tmpdir } from "os";
import { join, resolve } from "path";
import type { DecideOptions, PermissionEvaluateEvent, ScriptRunner, SetupContext } from "../opencode/plugin";

const { Tool } = await import("@opencode/plugin/effect");
const {
  claudeToolName,
  compactionDirective,
  createSetup: createSetupWithRegistry,
  decideBash: decideBashWithAuthority,
  decidePermission: decidePermissionWithAuthority,
  decidesBash,
  decisionMessage,
  guardEnvelope,
  GUARD_RUN_FAILURE,
  parseGuardOutput,
  permissionCommand,
  readAuthoritySnapshot,
  readLiveRegistry,
  validateAuthoritySnapshot,
  validateLiveRegistry,
  resolveWorkdir,
  rulesInjection,
  stripFrontmatter,
} = await import("../opencode/plugin");

const pluginRoot = resolve(import.meta.dir, "..");
const repoRoot = resolve(pluginRoot, "../..");
/** Independent generated-document oracle for legacy guard-count and registration-triangle tests. */
const RUNTIME_GUARDS = (
  JSON.parse(readFileSync(join(pluginRoot, "opencode", "opencode.json"), "utf-8")) as {
    bashGuards: Array<{ id: string; script: string }>;
  }
).bashGuards;

function registryForRoot(root: string): unknown {
  const fixture = join(root, "opencode", "registry.json");
  if (existsSync(fixture)) return JSON.parse(readFileSync(fixture, "utf-8")) as unknown;
  const document = JSON.parse(readFileSync(join(root, "opencode", "opencode.json"), "utf-8")) as {
    agentClassifications: Array<{ opencodeId: string; class: string }>;
  };
  return document.agentClassifications.map((entry) => ({
    id: entry.opencodeId,
    mode: entry.class === "main" || entry.class === "internal-non-review" ? "primary" : "subagent",
    hidden: entry.class === "internal-non-review",
  }));
}

/** Legacy must-PASS calls name build explicitly; new identity tests override this trailing option. */
function decideBash(
  tool: string,
  input: unknown,
  cwd: string,
  runner?: ScriptRunner,
  root = pluginRoot,
  options: DecideOptions = {},
) {
  return decideBashWithAuthority(tool, input, cwd, runner, root, {
    agent: "build",
    registryReader: () => registryForRoot(root),
    ...options,
  });
}

function decidePermission(
  action: unknown,
  resources: readonly unknown[],
  cwd: string,
  runner?: ScriptRunner,
  root = pluginRoot,
  options: DecideOptions = {},
) {
  return decidePermissionWithAuthority(action, resources, cwd, runner, root, {
    agent: "build",
    registryReader: () => registryForRoot(root),
    ...options,
  });
}

function createSetup(...args: Parameters<typeof createSetupWithRegistry>) {
  const root = args[1] ?? pluginRoot;
  const opts = args[5] ?? {};
  const registryReader = opts.registryReader ?? (() => registryForRoot(root));
  return createSetupWithRegistry(args[0], args[1], args[2], args[3], args[4], { ...opts, registryReader });
}

/** A script runner that records its calls and replays canned stdout, one entry per call. */
function fakeRunner(...outputs: string[]): {
  runs: { script: string; stdin: string; cwd: string }[];
  run: ScriptRunner;
} {
  let call = 0;
  const runs: { script: string; stdin: string; cwd: string }[] = [];
  const run: ScriptRunner = (script, stdin, cwd) => {
    runs.push({ script, stdin, cwd });
    const stdout = call < outputs.length ? outputs[call] : "";
    call += 1;
    return { status: 0, stdout, stderr: "" };
  };
  return { runs, run };
}

function guardPayload(payload: unknown): string {
  return JSON.stringify(payload);
}

function denial(reason: string): string {
  return guardPayload({
    hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: reason },
  });
}

/** A context whose hooks are captured rather than registered, so they can be driven directly. */
function fakeContext(options: { tool?: boolean; toolRejects?: boolean; directory?: string } = {}): {
  ctx: SetupContext;
  handlers: Record<string, (event: any) => unknown>;
  events: { type: string }[];
  subscribed: () => boolean;
} {
  const handlers: Record<string, (event: any) => any> = {};
  const events: { type: string }[] = [];
  let subscribed = false;
  const ctx: SetupContext = {
    location: { directory: options.directory ?? process.cwd() },
    permission: {
      hook: async (name, handler) => {
        handlers[`permission:${name}`] = (event) => {
          // Legacy must-PASS events predate identity. Repair only an absent key; an explicitly
          // present undefined/null/unknown identity remains a default-deny fixture.
          if (event !== null && typeof event === "object" && !("agent" in event)) event.agent = "build";
          return handler(event);
        };
      },
    },
    ...(options.tool === false
      ? {}
      : {
          tool: {
            hook: async (name: string, handler: (event: { tool?: unknown; id?: unknown; input?: unknown }) => unknown) => {
              if (options.toolRejects === true) throw new Error("the runtime rejected execute.before");
              handlers[`tool:${name}`] = handler;
            },
          },
        }),
    session: { hook: async (name, handler) => void (handlers[`session:${name}`] = handler) },
    event: {
      subscribe: () => {
        subscribed = true;
        return {
          async *[Symbol.asyncIterator]() {
            for (const event of events) yield event;
          },
        };
      },
    },
  };
  return { ctx, handlers, events, subscribed: () => subscribed };
}

describe("opencode plugin — the load shape the runtime requires", () => {
  test("the default export carries an id and a setup function (the V1 named-export form is rejected)", async () => {
    const module = await import("../opencode/plugin");
    expect(module.default.id).toBe("soleur");
    expect(typeof module.default.setup).toBe("function");
  });

  test("the only non-node import is the host-provided Tool constructor", () => {
    const source = readFileSync(join(pluginRoot, "opencode/plugin.ts"), "utf8");
    const imports = source.split("\n").filter((line) => /^import\b/.test(line));
    expect(imports.length).toBeGreaterThan(0);
    const hostImports = imports.filter((line) => line.includes("@opencode"));
    expect(hostImports).toEqual(['import { Tool } from "@opencode/plugin/effect";']);
    for (const line of imports.filter((entry) => !entry.includes("@opencode"))) expect(line).toContain('from "node:');
    expect(imports.some((line) => line.includes("@opencode/schema/tool"))).toBe(false);
    expect(imports.some((line) => line.includes("sync-opencode-adapter") || line.includes("agent-registry"))).toBe(false);
  });
});

describe("opencode plugin — the tool map and the guard envelope", () => {
  // `shell` is the measured wire name (§12.1); `bash` is the V1 docs' permission-key spelling.
  // A stale map here is the quietest possible failure: the guards simply never fire.
  test("the measured wire name `shell` maps to Bash, and so does the documented `bash`", () => {
    expect(claudeToolName("shell")).toBe("Bash");
    expect(claudeToolName("bash")).toBe("Bash");
  });

  test("only Bash is decided, so no process is spawned for a call no guard would read", () => {
    for (const tool of ["write", "read", "edit", "grep", "glob", "task", "skill", "webfetch", "execute"]) {
      expect(guardEnvelope(tool, { command: "ls" }, "/project")).toBeUndefined();
    }
    expect(guardEnvelope("shell", { command: "ls" }, "/project")).toBeDefined();
  });

  test("the envelope is the Claude PreToolUse shape the guard scripts parse", () => {
    const parsed = JSON.parse(guardEnvelope("shell", { command: "rm -rf /" }, "/project") as string);
    expect(parsed.hook_event_name).toBe("PreToolUse");
    expect(parsed.tool_name).toBe("Bash");
    expect(parsed.tool_input).toEqual({ command: "rm -rf /" });
    expect(parsed.cwd).toBe("/project");
  });

  test("tool_input is passed through whole, so the guard can still ask on a non-string command", () => {
    const input = { command: { nested: true }, extra: 1 };
    const parsed = JSON.parse(guardEnvelope("shell", input, "/project") as string);
    expect(parsed.tool_input).toEqual(input);
    const absent = JSON.parse(guardEnvelope("shell", undefined, "/project") as string);
    expect(absent.tool_input).toEqual({});
  });

  test("the tool-name map normalises to the names the guard scripts decide on", () => {
    expect(claudeToolName("apply_patch")).toBe("Write");
    expect(claudeToolName("question")).toBe("AskUserQuestion");
    expect(claudeToolName("not-a-real-tool")).toBe("not-a-real-tool");
  });

  test("decideBash runs no guard at all for a non-Bash tool", () => {
    const { runs, run } = fakeRunner();
    expect(decideBash("write", { filePath: "/tmp/x" }, "/project", run)).toBeUndefined();
    expect(runs.length).toBe(0);
  });
});

describe("opencode plugin — a permission event becomes a decision", () => {
  test("a shell call's command is the joined resource list (measured shape: exactly one string)", () => {
    expect(permissionCommand(["echo hello-from-probe"])).toBe("echo hello-from-probe");
    // Joining rather than indexing cannot lose text if a call ever carries more than one.
    expect(permissionCommand(["a", "b"])).toBe("a\nb");
    expect(permissionCommand(["a", 7, null, "b"])).toBe("a\nb");
  });

  test("a shell action decides; any other action spawns nothing", () => {
    const { runs, run } = fakeRunner(denial("nope"));
    expect(decidePermission("shell", ["rm -rf /"], "/project", run)?.decision).toBe("deny");
    expect(runs.length).toBe(1);

    const read = fakeRunner(denial("nope"));
    expect(decidePermission("read", ["probe.txt"], "/project", read.run)).toBeUndefined();
    expect(read.runs.length).toBe(0);

    const glob = fakeRunner(denial("nope"));
    expect(decidePermission("glob", ["**/x"], "/project", glob.run)).toBeUndefined();
    expect(glob.runs.length).toBe(0);
  });

  test("a non-string action is declined rather than thrown on", () => {
    const { runs, run } = fakeRunner(denial("nope"));
    expect(decidePermission(undefined, ["rm -rf /"], "/project", run)).toBeUndefined();
    expect(decidePermission(42, ["rm -rf /"], "/project", run)).toBeUndefined();
    expect(runs.length).toBe(0);
  });

  test("the command reaches the guard in the Claude envelope", () => {
    const { runs, run } = fakeRunner("");
    decidePermission("shell", ["rm -rf /"], "/project", run);
    const envelope = JSON.parse(runs[0].stdin);
    expect(envelope.tool_name).toBe("Bash");
    expect(envelope.tool_input).toEqual({ command: "rm -rf /" });
  });
});

describe("opencode plugin — decisions", () => {
  test("a deny payload is read out of the guard's stdout", () => {
    expect(parseGuardOutput(denial("nope"))).toEqual({ decision: "deny", reason: "nope" });
  });

  test("an ask payload is read as an ask, so it can be delivered as an ask", () => {
    const stdout = guardPayload({
      hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: "confirm" },
    });
    expect(parseGuardOutput(stdout)).toEqual({ decision: "ask", reason: "confirm" });
  });

  test("no output, a non-decision payload and garbage are all 'no decision', never an allow-with-reason", () => {
    expect(parseGuardOutput("")).toBeUndefined();
    expect(parseGuardOutput("   \n")).toBeUndefined();
    expect(parseGuardOutput(guardPayload({ hookSpecificOutput: { hookEventName: "PreToolUse" } }))).toBeUndefined();
    expect(parseGuardOutput("not json at all")).toBeUndefined();
    expect(parseGuardOutput(guardPayload([]))).toBeUndefined();
  });

  test("a diagnostic line before the JSON does not hide the decision", () => {
    expect(parseGuardOutput(`warning: something\n${denial("r")}\n`)).toEqual({ decision: "deny", reason: "r" });
  });

  test("the first guard to decide ends the walk, and its id is recorded", () => {
    const { runs, run } = fakeRunner(denial("first"));
    const decision = decideBash("shell", { command: "x" }, "/project", run);
    expect(decision).toEqual({ guard: RUNTIME_GUARDS[0].id, decision: "deny", reason: "first" });
    expect(runs.length).toBe(1);
    expect(runs[0].script).toBe(join(pluginRoot, RUNTIME_GUARDS[0].script));
  });

  test("a guard that declines falls through to the next one", () => {
    const { runs, run } = fakeRunner("", denial("second"));
    const decision = decideBash("shell", { command: "x" }, "/project", run);
    expect(decision?.guard).toBe(RUNTIME_GUARDS[1].id);
    expect(runs.length).toBe(2);
  });

  test("every guard declining means the call proceeds unchanged", () => {
    const { run } = fakeRunner("", "");
    expect(decideBash("shell", { command: "ls -la" }, "/project", run)).toBeUndefined();
  });

  test("a decision's message names the guard and carries the reason verbatim", () => {
    const message = decisionMessage({ guard: "destructive-command-guard", decision: "deny", reason: "the reason" });
    expect(message).toContain("destructive-command-guard");
    expect(message).toContain("the reason");
  });

  test("an empty reason still produces a message", () => {
    expect(decisionMessage({ guard: "g", decision: "ask", reason: "" }).length).toBeGreaterThan(0);
  });
});

describe("opencode plugin — the guards themselves fire through the plugin (live)", () => {
  test("a recursive delete of / is refused, and a benign listing is not", () => {
    const destructive = decidePermission("shell", ["rm -rf /"], process.cwd());
    expect(destructive?.decision).toBe("deny");
    expect(destructive?.guard).toBe("destructive-command-guard");

    expect(decidePermission("shell", ["ls -la"], process.cwd())).toBeUndefined();
  });

  test("an unrouted agent-browser snapshot is refused by the credential guard", () => {
    const decision = decidePermission("shell", ["agent-browser snapshot"], process.cwd());
    expect(decision?.guard).toBe("browser-snapshot-credential-guard");
    expect(decision?.decision).toBe("deny");
  });

  test("at least one guard reaches `ask`, or the ask half of the contract is untested", () => {
    // The ask path is the one a throw-based binding would have destroyed, so its existence
    // has to be pinned against the real script, not only against a fake runner.
    const asks = ["terraform destroy", "git push --force origin main"].filter(
      (command) => decidePermission("shell", [command], process.cwd())?.decision === "ask",
    );
    expect(asks.length).toBeGreaterThan(0);
  });

  test("every bound guard script exists in the plugin", () => {
    for (const guard of RUNTIME_GUARDS) expect(existsSync(join(pluginRoot, guard.script))).toBe(true);
  });
});

describe("opencode plugin — the guard's decision lands on the permission event", () => {
  test("a deny sets effect=deny and carries the reason in message", async () => {
    const { ctx, handlers } = fakeContext();
    // The real runner: this is the production path, guard script and all.
    await createSetup(undefined, pluginRoot, () => {})(ctx);
    const event: PermissionEvaluateEvent = { action: "shell", resources: ["rm -rf /"], effect: "allow" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("deny");
    expect(event.message).toContain("destructive-command-guard");
  });

  test("an ask stays an ask — the real prompt, not a downgraded refusal", async () => {
    const stdout = guardPayload({
      hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: "confirm this" },
    });
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner(stdout, stdout).run, pluginRoot, () => {})(ctx);
    const event: PermissionEvaluateEvent = { action: "shell", resources: ["terraform apply"], effect: "allow" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("ask");
    expect(event.message).toContain("confirm this");
  });

  test("a call no guard decides is left exactly as the permission ruleset returned it", async () => {
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner("", "").run, pluginRoot, () => {})(ctx);
    const event: PermissionEvaluateEvent = { action: "shell", resources: ["ls -la"], effect: "allow" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("allow");
    expect(event.message).toBeUndefined();
  });

  test("a non-shell action is not touched", async () => {
    const { runs, run } = fakeRunner(denial("nope"));
    const { ctx, handlers } = fakeContext();
    await createSetup(run, pluginRoot, () => {})(ctx);
    const event: PermissionEvaluateEvent = { action: "read", resources: ["probe.txt"], effect: "allow" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("allow");
    expect(runs.length).toBe(0);
  });

  test("the session's own directory is the guard's working directory", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-guard-cwd-"));
    try {
      const { runs, run } = fakeRunner(denial("no"));
      const { ctx, handlers } = fakeContext();
      ctx.location = { directory: dir };
      await createSetup(run, pluginRoot, () => {})(ctx);
      handlers["permission:evaluate"]({ action: "shell", resources: ["rm -rf /"], effect: "allow" });
      expect(runs[0].cwd).toBe(dir);
      expect(JSON.parse(runs[0].stdin).cwd).toBe(dir);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("opencode plugin — the per-call workdir reaches the guard envelope (#10819)", () => {
  function tempDir(prefix: string): string {
    return mkdtempSync(join(tmpdir(), prefix));
  }

  /**
   * Drive one Bash tool call and the permission event that follows it, exactly as measured: the
   * tool hook fires FIRST with the call id, then `external_directory` (optional), then `shell` —
   * both carrying the same `source.id`.
   */
  async function drive(options: {
    directory: string;
    workdir?: unknown;
    id?: string;
    messageID?: string;
    action?: string;
    sourceID?: string | undefined;
    sourceMessageID?: string;
    withoutSource?: boolean;
    tool?: boolean;
    toolRejects?: boolean;
  }): Promise<{
    event: PermissionEvaluateEvent;
    runs: { script: string; stdin: string; cwd: string }[];
    lines: string[];
    reports: string[];
    handlers: Record<string, (event: any) => unknown>;
  }> {
    const { runs, run } = fakeRunner("");
    const { ctx, handlers } = fakeContext({
      directory: options.directory,
      ...(options.tool === undefined ? {} : { tool: options.tool }),
      ...(options.toolRejects === undefined ? {} : { toolRejects: options.toolRejects }),
    });
    const lines: string[] = [];
    const reports: string[] = [];
    await createSetup(
      run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
    )(ctx);
    const id = options.id ?? "call_1";
    const messageID = options.messageID ?? "msg_1";
    const capture = handlers["tool:execute.before"];
    if (capture !== undefined) {
      const input: Record<string, unknown> = { command: "rm -rf build" };
      if (options.workdir !== undefined) input["workdir"] = options.workdir;
      capture({ tool: "shell", id, messageID, input });
    }
    const event: PermissionEvaluateEvent = {
      action: options.action ?? "shell",
      resources: ["rm -rf build"],
      effect: "allow",
      ...(options.withoutSource === true
        ? {}
        : {
            source: {
              type: "tool",
              id: options.sourceID === undefined ? id : options.sourceID,
              messageID: options.sourceMessageID ?? messageID,
            },
          }),
    };
    handlers["permission:evaluate"](event);
    return { event, runs, lines, reports, handlers };
  }

  test("a captured workdir becomes the envelope cwd and the runner cwd", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { runs, lines, reports } = await drive({ directory: session, workdir });
      const physical = realpathSync(workdir);
      expect(runs.length).toBe(RUNTIME_GUARDS.length);
      expect(runs[0].cwd).toBe(physical);
      expect(JSON.parse(runs[0].stdin).cwd).toBe(physical);
      expect(lines.filter((line) => line.includes("workdir-correlated")).length).toBe(1);
      // The success path is the common one, so it must not teach the operator to ignore stderr.
      expect(reports).toEqual([]);
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("no workdir is the normal path: the session directory, and no line at all", async () => {
    const session = tempDir("oc-session-");
    try {
      const { runs, lines, reports } = await drive({ directory: session });
      expect(runs[0].cwd).toBe(session);
      expect(JSON.parse(runs[0].stdin).cwd).toBe(session);
      expect(lines).toEqual([]);
      expect(reports).toEqual([]);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a workdir equal to the session directory is the same decision, and is still recorded", async () => {
    const session = tempDir("oc-session-");
    try {
      const { runs, lines } = await drive({ directory: session, workdir: session });
      expect(runs[0].cwd).toBe(realpathSync(session));
      expect(JSON.parse(runs[0].stdin).cwd).toBe(realpathSync(session));
      expect(lines.filter((line) => line.includes("workdir-correlated")).length).toBe(1);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a relative workdir resolves against the session directory", async () => {
    const session = tempDir("oc-session-");
    try {
      mkdirSync(join(session, "sub"));
      const { runs } = await drive({ directory: session, workdir: "sub" });
      expect(runs[0].cwd).toBe(join(realpathSync(session), "sub"));
      expect(JSON.parse(runs[0].stdin).cwd).toBe(join(realpathSync(session), "sub"));
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a symlinked workdir is reported as the physical directory the command runs in", async () => {
    const session = tempDir("oc-session-");
    const target = tempDir("oc-target-");
    try {
      const link = join(session, "link");
      symlinkSync(target, link);
      const { runs } = await drive({ directory: session, workdir: link });
      expect(runs[0].cwd).toBe(realpathSync(target));
      expect(JSON.parse(runs[0].stdin).cwd).toBe(realpathSync(target));
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(target, { recursive: true, force: true });
    }
  });

  test("a permission event with no tool source is loud and falls back to the session directory", async () => {
    const session = tempDir("oc-session-");
    try {
      const { runs, lines, reports } = await drive({ directory: session, withoutSource: true });
      expect(runs[0].cwd).toBe(session);
      expect(lines.some((line) => line.includes("workdir-uncorrelated") && line.includes("cause=source-not-tool"))).toBe(true);
      expect(reports.some((line) => line.includes("the ids the capture is keyed by"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a non-tool source carrying a live call id does not inherit a captured workdir", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { runs, lines, handlers } = await drive({ directory: session, workdir });
      const event: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "rule", id: "call_1", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](event);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(session);
      expect(lines.some((line) => line.includes("cause=source-not-tool"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("a permission event with no message id is uncorrelated rather than keyed on half an id", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { runs, lines, handlers } = await drive({ directory: session, workdir });
      const event: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_1" },
      };
      handlers["permission:evaluate"](event);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(session);
      expect(lines.some((line) => line.includes("cause=message-id-absent"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("a call the tool hook never recorded is loud, not silently 'no workdir'", async () => {
    const session = tempDir("oc-session-");
    try {
      // The tool surface is bound, but this test fires no capture: a lookup miss must be visible.
      const { runs, lines, reports } = await drive({ directory: session, sourceID: "call_never_captured" });
      expect(runs[0].cwd).toBe(session);
      expect(lines.some((line) => line.includes("cause=no-capture"))).toBe(true);
      expect(reports.some((line) => line.includes("recorded nothing"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a captured workdir that no longer exists still runs the guards, then prompts", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-vanished-");
    try {
      const { runs, lines, reports, handlers } = await drive({ directory: session, workdir });
      expect(runs.length).toBe(RUNTIME_GUARDS.length);
      rmSync(workdir, { recursive: true, force: true });
      const event: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_2", messageID: "msg_1" },
      };
      handlers["tool:execute.before"]({ tool: "shell", id: "call_2", messageID: "msg_1", input: { workdir } });
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("ask");
      expect(event.message).toContain(workdir);
      expect(lines.some((line) => line.includes("workdir-unusable"))).toBe(true);
      expect(reports.some((line) => line.includes("not a directory this plugin can use"))).toBe(true);
      // The guards still ran — against the session directory — because their cwd-independent
      // classes must not be skipped when the requested directory is unknown.
      expect(runs.length).toBe(RUNTIME_GUARDS.length * 2);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(session);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("an unusable workdir never relaxes an arriving deny into a prompt", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-vanished-");
    const denialPayload = denial("never run this");
    try {
      const { runs, run } = fakeRunner(denialPayload);
      const { ctx, handlers } = fakeContext({ directory: session });
      await createSetup(run, pluginRoot, () => {}, () => {})(ctx);
      rmSync(workdir, { recursive: true, force: true });
      handlers["tool:execute.before"]({ tool: "shell", id: "c1", messageID: "m1", input: { workdir } });
      const event: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "deny",
        source: { type: "tool", id: "c1", messageID: "m1" },
      };
      handlers["permission:evaluate"](event);
      // The ruleset denied and the guard denied: the ask branch must not overwrite either.
      expect(event.effect).toBe("deny");
      expect(event.message).not.toContain("not a usable directory");
      expect(runs.length).toBeGreaterThan(0);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a workdir that exists but is not a directory is unusable, not absent", async () => {
    const session = tempDir("oc-session-");
    try {
      const file = join(session, "not-a-directory");
      writeFileSync(file, "x");
      const { runs, lines } = await drive({ directory: session, workdir: file });
      // The guards ran against the session directory, and the decision escalated.
      expect(JSON.parse(runs[0].stdin).cwd).toBe(session);
      expect(lines.some((line) => line.includes("workdir-unusable"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("the V1 `bash` action correlates like `shell`", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { runs, lines } = await drive({ directory: session, workdir, action: "bash" });
      expect(runs[0].cwd).toBe(realpathSync(workdir));
      expect(lines.some((line) => line.includes("workdir-correlated"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("the external_directory event that fires first with the same id does not consume the capture", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { handlers, runs } = await drive({ directory: session, workdir });
      const external: PermissionEvaluateEvent = {
        action: "external_directory",
        resources: [`${workdir}/*`],
        effect: "allow",
        source: { type: "tool", id: "call_1", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](external);
      expect(external.effect).toBe("allow");
      expect(runs.length).toBe(RUNTIME_GUARDS.length);
      const shell: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_1", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](shell);
      expect(runs.length).toBe(RUNTIME_GUARDS.length * 2);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(realpathSync(workdir));
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("a second evaluation of the same call still correlates (the capture is never deleted)", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { handlers, runs } = await drive({ directory: session, workdir });
      const again: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_1", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](again);
      expect(runs.length).toBe(RUNTIME_GUARDS.length * 2);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(realpathSync(workdir));
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("the same call id in another message does not inherit the first call's workdir", async () => {
    const session = tempDir("oc-session-");
    const workdir = tempDir("oc-workdir-");
    try {
      const { runs } = await drive({ directory: session, workdir, sourceMessageID: "msg_other" });
      expect(runs[0].cwd).toBe(session);
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("a runtime with no tool surface says so once, on stderr and in the log, and still decides", async () => {
    const session = tempDir("oc-session-");
    try {
      const { runs, lines, reports } = await drive({ directory: session, tool: false, withoutSource: true });
      expect(lines.filter((line) => line.includes("no-tool-hook-surface")).length).toBe(1);
      expect(reports.filter((line) => line.includes("no usable `tool.execute.before` surface")).length).toBe(1);
      expect(runs[0].cwd).toBe(session);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a rejected tool registration is treated as absent and leaves the guards bound", async () => {
    const session = tempDir("oc-session-");
    try {
      const { runs, lines, reports } = await drive({ directory: session, toolRejects: true, withoutSource: true });
      expect(lines.filter((line) => line.includes("no-tool-hook-surface")).length).toBe(1);
      expect(reports.some((line) => line.includes("the runtime rejected execute.before"))).toBe(true);
      expect(runs[0].cwd).toBe(session);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("the capture tolerates a hostile event and never throws", async () => {
    const session = tempDir("oc-session-");
    try {
      const { handlers } = await drive({ directory: session });
      const hostile = { tool: "shell", id: "call_9", messageID: "msg_1", input: { workdir: 42 } };
      expect(() => handlers["tool:execute.before"](hostile)).not.toThrow();
      expect(hostile.input.workdir).toBe(42);
      const unkeyable = { tool: "shell", input: { workdir: "/tmp" } };
      expect(() => handlers["tool:execute.before"](unkeyable)).not.toThrow();
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a workdir the capture never saw is loud, and the token says which id was missing", async () => {
    const session = tempDir("oc-session-");
    try {
      const { lines, reports, handlers } = await drive({ directory: session });
      handlers["tool:execute.before"]({ tool: "shell", id: "call_7", input: { workdir: "/tmp" } });
      expect(lines.some((line) => line.includes("workdir-uncapturable") && line.includes("reason=message-id-absent"))).toBe(true);
      expect(reports.some((line) => line.includes("without the ids its permission event is keyed by"))).toBe(true);
      handlers["tool:execute.before"]({ tool: "shell", messageID: "msg_1", input: { workdir: "/tmp" } });
      expect(lines.some((line) => line.includes("workdir-uncapturable") && line.includes("reason=id-absent"))).toBe(true);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("a non-Bash tool call is not captured at all", async () => {
    const session = tempDir("oc-session-");
    try {
      const { lines, handlers } = await drive({ directory: session });
      handlers["tool:execute.before"]({ tool: "write", id: "call_1", messageID: "msg_1", input: { workdir: "/tmp" } });
      // No capture, so the following shell decision reports the miss rather than a capture.
      expect(lines.some((line) => line.includes("workdir-correlated"))).toBe(false);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("two live captures are consumed by key, so an out-of-order evaluation still correlates", async () => {
    const session = tempDir("oc-session-");
    const first = tempDir("oc-first-");
    const second = tempDir("oc-second-");
    try {
      const { runs, handlers } = await drive({ directory: session, workdir: first });
      handlers["tool:execute.before"]({ tool: "shell", id: "call_2", messageID: "msg_1", input: { workdir: second } });
      const later: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_2", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](later);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length].stdin).cwd).toBe(realpathSync(second));
      const earlier: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf build"],
        effect: "allow",
        source: { type: "tool", id: "call_1", messageID: "msg_1" },
      };
      handlers["permission:evaluate"](earlier);
      expect(JSON.parse(runs[RUNTIME_GUARDS.length * 2].stdin).cwd).toBe(realpathSync(first));
    } finally {
      rmSync(session, { recursive: true, force: true });
      rmSync(first, { recursive: true, force: true });
      rmSync(second, { recursive: true, force: true });
    }
  });

  test("resolveWorkdir separates absent, usable and unusable, and decidesBash answers the one predicate question", () => {
    const session = tempDir("oc-session-");
    try {
      expect(resolveWorkdir({}, session)).toEqual({ kind: "absent" });
      expect(resolveWorkdir(null, session)).toEqual({ kind: "absent" });
      expect(resolveWorkdir({ workdir: "" }, session)).toEqual({ kind: "absent" });
      expect(resolveWorkdir({ workdir: null }, session)).toEqual({ kind: "absent" });
      // A present but non-string value is a shape violation: judgment in the session directory
      // without saying so is the silence this change removes.
      expect(resolveWorkdir({ workdir: 42 }, session)).toEqual({ kind: "unusable", raw: "42" });
      expect(resolveWorkdir({ workdir: join(session, "missing") }, session)).toEqual({
        kind: "unusable",
        raw: join(session, "missing"),
      });
      expect(resolveWorkdir({ workdir: session }, session)).toEqual({ kind: "usable", path: realpathSync(session) });
      mkdirSync(join(session, "nested"));
      expect(resolveWorkdir({ workdir: "nested/.." }, session)).toEqual({ kind: "usable", path: realpathSync(session) });
      expect(decidesBash("shell")).toBe(true);
      expect(decidesBash("bash")).toBe(true);
      expect(decidesBash("read")).toBe(false);
    } finally {
      rmSync(session, { recursive: true, force: true });
    }
  });
});

describe("opencode plugin — a guard that cannot enter its working directory is diagnosed", () => {
  test("a spawn error names the directory instead of blaming the checkout", () => {
    const decision = decideBash(
      "shell",
      { command: "rm -rf build" },
      "/not/enterable",
      () => ({ status: null, stdout: "", stderr: "", error: "EACCES" }),
      pluginRoot,
    );
    expect(decision?.guard).toBe(GUARD_RUN_FAILURE);
    expect(decision?.decision).toBe("deny");
    expect(decision?.reason).toContain("EACCES");
    expect(decision?.reason).toContain("/not/enterable");
    expect(decision?.reason).not.toContain("may have moved");
  });

  test("the real runner reports the spawn error, so a missing cwd is not read as a moved checkout", () => {
    // Exercises `runScript`'s extraction — a hand-built ScriptRun would leave that line untested.
    const missing = join(tmpdir(), "oc-definitely-absent-dir", "nested");
    const decision = decideBash("shell", { command: "rm -rf build" }, missing);
    expect(decision?.decision).toBe("deny");
    expect(decision?.reason).toContain("not enterable");
    expect(decision?.reason).not.toContain("may have moved");
  });

  test("a guard timeout is not misdiagnosed as an unenterable directory", () => {
    // `spawnSync` sets `error.code = "ETIMEDOUT"` on the 12 s cap with `status: null`; the cwd
    // exists, so the directory sentence would send the operator to the wrong fix.
    const decision = decideBash(
      "shell",
      { command: "rm -rf build" },
      tmpdir(),
      () => ({ status: null, stdout: "", stderr: "", error: "ETIMEDOUT" }),
      pluginRoot,
    );
    expect(decision?.reason).not.toContain("not enterable");
    expect(decision?.reason).toContain("ETIMEDOUT");
    expect(decision?.reason).toContain("may have moved");
  });
});

describe("opencode plugin — the rule corpus and the compaction re-read", () => {
  test("frontmatter is stripped before injection", () => {
    expect(stripFrontmatter("---\nkey: value\n---\n\nBody\n")).toBe("\nBody\n");
    expect(stripFrontmatter("no frontmatter\n")).toBe("no frontmatter\n");
  });

  test("the corpus is read directly, with frontmatter stripped", () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      writeFileSync(join(dir, "AGENTS.rules.md"), "---\ntitle: rules\n---\n\n## Rule\n\nBody\n");
      expect(rulesInjection(dir, fakeRunner().run)).toBe("\n## Rule\n\nBody\n");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("a symlinked corpus is refused — the loader's prompt-injection defense is kept", () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      const target = join(dir, "elsewhere.md");
      writeFileSync(target, "## Rule\n");
      symlinkSync(target, join(dir, "AGENTS.rules.md"));
      expect(rulesInjection(dir, fakeRunner().run)).toBeUndefined();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the canonical loader wins when the repository carries it", () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      mkdirSync(join(dir, ".claude", "hooks"), { recursive: true });
      writeFileSync(join(dir, ".claude", "hooks", "session-rules-loader.sh"), "#!/usr/bin/env bash\nexit 0\n");
      writeFileSync(join(dir, "AGENTS.rules.md"), "---\nt: r\n---\n\ndirect\n");
      const { runs, run } = fakeRunner(
        JSON.stringify({
          hookSpecificOutput: { hookEventName: "SessionStart", additionalContext: "from the canonical loader" },
        }),
      );
      expect(rulesInjection(dir, run)).toBe("from the canonical loader");
      expect(runs.length).toBe(1);
      const envelope = JSON.parse(runs[0].stdin);
      expect(envelope.hook_event_name).toBe("SessionStart");
      expect(envelope.cwd).toBe(dir);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("no corpus and no loader is no injection — not an empty one", () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      expect(rulesInjection(dir, fakeRunner().run)).toBeUndefined();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the compaction directive names the corpus and says why a summary is not enough", () => {
    expect(compactionDirective()).toContain("AGENTS.rules.md");
    expect(compactionDirective()).toContain("checkpoint summary");
  });

  test("rules are injected once per session, then again after a compaction", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      writeFileSync(join(dir, "AGENTS.rules.md"), "---\nt: r\n---\n\nBODY\n");
      const { ctx, handlers } = fakeContext();
      ctx.location = { directory: dir };
      await createSetup(fakeRunner().run, pluginRoot, () => {})(ctx);
      const context = handlers["session:context"];
      const compaction = handlers["session:compaction"];

      const first: { system: { text: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
      context(first);
      expect(first.system.length).toBe(1);
      expect(first.system[0].text).toContain("BODY");

      const second: { system: { text: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
      context(second);
      expect(second.system.length).toBe(0);

      compaction({ sessionID: "ses_1" });
      const third: { system: { text: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
      context(third);
      expect(third.system.length).toBe(2);
      expect(third.system[0].text).toContain("checkpoint summary");
      expect(third.system[1].text).toContain("BODY");

      const fourth: { system: { text: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
      context(fourth);
      expect(fourth.system.length).toBe(0);

      const other: { system: { text: string }[]; sessionID: string } = { system: [], sessionID: "ses_2" };
      context(other);
      expect(other.system.length).toBe(1);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("the compaction hook itself injects nothing — its event reaches only the summary call", async () => {
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner().run, pluginRoot, () => {})(ctx);
    const event = { system: [] as { text: string }[], sessionID: "ses_1", messages: [] };
    handlers["session:compaction"](event);
    expect(event.system.length).toBe(0);
  });
});

describe("opencode plugin — the completion observer cannot enforce anything", () => {
  test("session lifecycle events are recorded with the advisory marker; nothing else is", async () => {
    const { ctx, events, subscribed } = fakeContext();
    events.push({ type: "session.inbox.delivered" }, { type: "model.updated" }, { type: "session.execution.started" });
    const lines: string[] = [];
    await createSetup(fakeRunner().run, pluginRoot, (line) => void lines.push(line))(ctx);
    await new Promise((resolvePromise) => setTimeout(resolvePromise, 20));
    expect(subscribed()).toBe(true);
    expect(lines.length).toBe(2);
    for (const line of lines) {
      expect(line).toContain("advisory-completion-marker-not-enforceable");
      expect(line).toContain("session.");
    }
  });

  test("a broken event stream is recorded, not thrown into the session", async () => {
    const ctx = {
      location: { directory: process.cwd() },
      permission: { hook: async () => ({}) },
      session: { hook: async () => ({}) },
      tool: { hook: async () => ({}) },
      event: {
        subscribe: () => ({
          async *[Symbol.asyncIterator]() {
            throw new Error("stream died");
          },
        }),
      },
    } as unknown as SetupContext;
    const lines: string[] = [];
    await createSetup(fakeRunner().run, pluginRoot, (line) => void lines.push(line))(ctx);
    await new Promise((resolvePromise) => setTimeout(resolvePromise, 20));
    expect(lines.length).toBe(1);
    expect(lines[0]).toContain("event-stream-error");
  });
});

describe("opencode hook disposition ledger", () => {
  const ledger = readFileSync(join(repoRoot, ".claude/hooks/opencode-dispositions.tsv"), "utf8")
    .split("\n")
    .filter((line) => line !== "" && !line.startsWith("#"))
    .map((line) => line.split("\t"));

  test("every row is exactly 7 TAB-separated fields with no empty field", () => {
    expect(ledger.length).toBeGreaterThan(0);
    for (const row of ledger) {
      expect(row.length).toBe(7);
      for (const field of row) expect(field).not.toBe("");
    }
  });

  test("every row carries a disposition from the closed set", () => {
    const allowed = new Set(["bind", "downgraded", "already-covered-by-config", "absent-with-reason"]);
    for (const row of ledger) expect(allowed.has(row[4])).toBe(true);
  });

  test("every generated guard has one measured row; review-shell stays downgraded pending direct proof", () => {
    for (const guard of RUNTIME_GUARDS) {
      const rows = ledger.filter((row) => row[5].includes(`${guard.id}.sh`));
      expect(rows.length).toBe(1);
      expect(rows[0][1]).toBe('ctx.permission.hook("evaluate")');
      const reviewGuard = guard.id === "review-seat-guard";
      expect(rows[0][4]).toBe(reviewGuard ? "downgraded" : "bind");
      if (reviewGuard) expect(rows[0][5]).toContain("permanently downgraded");
    }
  });

  test("the surfaces that were considered and rejected are recorded, not left implicit", () => {
    const rows = ledger.map((row) => row.join("\t"));
    // A Stop contract does not exist on this harness (measurement §6.6).
    const stop = rows.filter((row) => row.includes("\tStop\t"));
    expect(stop.length).toBe(1);
    expect(stop[0]).toContain("absent-with-reason");
    // operator-stage-approval needs a rewrite AND an ask, and no single surface offers both.
    const operatorStage = rows.filter((row) => row.includes("operator-stage-approval.sh"));
    expect(operatorStage.length).toBe(1);
    expect(operatorStage[0]).toContain("absent-with-reason");
  });

  test("Bash capture and top-level execute have distinct measured ledger rows", () => {
    const rows = ledger.filter((row) => row[1].includes('ctx.tool.hook("execute.before")'));
    expect(rows.length).toBe(2);
    const capture = rows.filter((row) => row[3] === "Bash" && row[5].includes("capture-only"));
    expect(capture.length).toBe(1);
    expect(capture[0][2]).toBe("PreToolUse");
    expect(capture[0][4]).toBe("bind");
    expect(capture[0][5]).toContain("delivers no decision");

    const execute = rows.filter((row) => row[3] === "execute");
    expect(execute.length).toBe(1);
    expect(execute[0][2]).toBe("PreToolUse");
    expect(execute[0][4]).toBe("downgraded");
    expect(execute[0][5]).toContain("RS-EXECUTE");
    expect(execute[0][5]).toContain("GUARD_RUN_FAILURE");
    expect(execute[0][5]).toContain("nested tools retain independent hooks");
    expect(execute[0][5]).toContain("Non-review execute is not a sandbox");
    expect(execute[0][5]).toContain("permanently downgraded");
  });

  test("the one downgrade that matters is recorded by name", () => {
    const downgrades = ledger.filter((row) => row[4] === "downgraded").map((row) => row.join("\t"));
    expect(downgrades.some((row) => row.includes("compaction"))).toBe(true);
  });

  test("every canonical hook in hooks.json is named somewhere in the ledger", () => {
    const { hooks } = JSON.parse(readFileSync(join(pluginRoot, "hooks/hooks.json"), "utf8")) as {
      hooks: Record<string, { hooks: { command: string }[] }[]>;
    };
    const commands = new Set<string>();
    for (const registrations of Object.values(hooks)) {
      for (const registration of registrations) {
        for (const hook of registration.hooks) {
          const match = hook.command.match(/hooks\/([a-z-]+)\.sh/);
          if (match) commands.add(match[1]);
        }
      }
    }
    const ledgerText = ledger.map((row) => row.join("\t")).join("\n");
    for (const name of commands) expect(ledgerText).toContain(`${name}.sh`);
  });
});

describe("opencode plugin — a guard that cannot run fails closed (review fix, 2026-10-19)", () => {
  test("a guard exiting non-zero with no decision is a deny that names the dead path", () => {
    const run: ScriptRunner = () => ({
      status: 127,
      stdout: "",
      stderr: "bash: /nope/hooks/browser-snapshot-credential-guard.sh: No such file or directory",
    });
    const decision = decideBash("shell", { command: "rm -rf /" }, "/project", run, "/nope", {
      authorityReader: () => readAuthoritySnapshot(pluginRoot),
      registryReader: () => registryForRoot(pluginRoot),
    });
    expect(decision?.decision).toBe("deny");
    expect(decision?.guard).toBe(GUARD_RUN_FAILURE);
    expect(decision?.reason).toContain(join("/nope", RUNTIME_GUARDS[0].script));
  });

  test("a timed-out or unspawnable guard (status null) is a deny, never an implicit allow", () => {
    const run: ScriptRunner = () => ({ status: null, stdout: "", stderr: "" });
    const decision = decideBash("shell", { command: "terraform destroy" }, "/project", run, "/nope", {
      authorityReader: () => readAuthoritySnapshot(pluginRoot),
      registryReader: () => registryForRoot(pluginRoot),
    });
    expect(decision?.decision).toBe("deny");
    expect(decision?.guard).toBe(GUARD_RUN_FAILURE);
  });

  test("a guard that ran and declined still passes the call through unchanged", () => {
    const { run } = fakeRunner("", "");
    expect(decideBash("shell", { command: "ls -la" }, "/project", run)).toBeUndefined();
  });

  test("the failure lands as deny on the event and is announced in the event log", async () => {
    const written: string[] = [];
    const run: ScriptRunner = () => ({ status: 127, stdout: "", stderr: "" });
    const { ctx, handlers } = fakeContext();
    await createSetup(
      run,
      "/nope",
      (line) => void written.push(line),
      undefined,
      undefined,
      {
        authorityReader: () => readAuthoritySnapshot(pluginRoot),
        registryReader: () => registryForRoot(pluginRoot),
      },
    )(ctx);
    const event: PermissionEvaluateEvent = { action: "shell", resources: ["rm -rf /"], effect: "allow" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("deny");
    expect(event.message).toContain(GUARD_RUN_FAILURE);
    expect(written.some((line) => line.includes("guard-run-failure"))).toBe(true);
  });

  test("an arriving deny is never relaxed to an ask", async () => {
    const ask = guardPayload({
      hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: "confirm" },
    });
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner(ask, ask).run, pluginRoot, () => {})(ctx);
    const event: PermissionEvaluateEvent = { action: "shell", resources: ["terraform apply"], effect: "deny" };
    handlers["permission:evaluate"](event);
    expect(event.effect).toBe("deny");
    expect(event.message).toBeUndefined();
  });
});

describe("opencode plugin — unkeyed and malformed context events (review fix, 2026-10-19)", () => {
  test("a context event without a sessionID injects every time instead of sharing one bucket", async () => {
    const dir = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    try {
      writeFileSync(join(dir, "AGENTS.rules.md"), "---\nt: r\n---\n\nBODY\n");
      const { ctx, handlers } = fakeContext();
      ctx.location = { directory: dir };
      await createSetup(fakeRunner().run, pluginRoot, () => {})(ctx);
      const context = handlers["session:context"];
      const first: { system: unknown[] } = { system: [] };
      const second: { system: unknown[] } = { system: [] };
      context(first);
      context(second);
      expect(first.system.length).toBe(1);
      expect(second.system.length).toBe(1);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("every injection decision is observable, so silence is distinguishable from working", async () => {
    const withCorpus = mkdtempSync(join(tmpdir(), "opencode-rules-"));
    const withoutCorpus = mkdtempSync(join(tmpdir(), "opencode-norules-"));
    try {
      writeFileSync(join(withCorpus, "AGENTS.rules.md"), "BODY\n");
      const injected: string[] = [];
      const present = fakeContext();
      present.ctx.location = { directory: withCorpus };
      await createSetup(fakeRunner().run, pluginRoot, (line) => void injected.push(line))(present.ctx);
      present.handlers["session:context"]({ system: [], sessionID: "ses_1" });
      expect(injected.some((line) => line.includes("injected:"))).toBe(true);

      const missing: string[] = [];
      const bare = fakeContext();
      bare.ctx.location = { directory: withoutCorpus };
      await createSetup(fakeRunner().run, pluginRoot, (line) => void missing.push(line))(bare.ctx);
      bare.handlers["session:context"]({ system: [], sessionID: "ses_1" });
      expect(missing.some((line) => line.includes("no-corpus"))).toBe(true);
    } finally {
      rmSync(withCorpus, { recursive: true, force: true });
      rmSync(withoutCorpus, { recursive: true, force: true });
    }
  });

  test("a non-array `system` is reported rather than silently skipping the injection", async () => {
    const written: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner().run, pluginRoot, (line) => void written.push(line))(ctx);
    handlers["session:context"]({ system: "not-an-array", sessionID: "ses_1" });
    expect(written.some((line) => line.includes("no-system-array"))).toBe(true);
  });

  test("an unkeyed compaction arms nothing and says so, instead of poisoning a shared bucket", async () => {
    const written: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(fakeRunner().run, pluginRoot, (line) => void written.push(line))(ctx);
    handlers["session:compaction"]({});
    expect(written.some((line) => line.includes("unkeyed"))).toBe(true);
  });
});

describe("opencode guard registration triangle (review fix, 2026-10-19)", () => {
  // The hooks.json ↔ generated runtime bashGuards ↔ ledger triangle, closed in the direction that was open. A
  // third PreToolUse Bash guard added to hooks/hooks.json with a `bind` ledger row used to pass
  // both existing two-way pins while `plugin.ts` never bound it — silently absent on OpenCode,
  // with the ledger asserting that it was bound.
  const hooksJson = JSON.parse(readFileSync(join(pluginRoot, "hooks/hooks.json"), "utf8")) as {
    hooks: Record<string, { hooks: { command: string }[] }[]>;
  };
  const ledger = readFileSync(join(repoRoot, ".claude/hooks/opencode-dispositions.tsv"), "utf8")
    .split("\n")
    .filter((line) => line !== "" && !line.startsWith("#"))
    .map((line) => line.split("\t"));
  const bound = new Set(RUNTIME_GUARDS.map((guard) => guard.script.replace(/^hooks\//, "")));

  /** `hooks/<name>.sh` from a hooks.json command string. */
  const scriptOf = (command: string): string => (command.match(/hooks\/[a-z-]+\.sh/) ?? [""])[0].replace(/^hooks\//, "");

  test("every PreToolUse guard in hooks.json is bound by the plugin, or is a recorded absence", () => {
    const preToolUse = (hooksJson.hooks["PreToolUse"] ?? []).flatMap((registration) => registration.hooks);
    expect(preToolUse.length).toBeGreaterThan(0);
    const arbitrated = new Set(
      ledger.filter((row) => row[4] === "absent-with-reason" || row[4] === "downgraded").map((row) => (row[5].match(/hooks\/[a-z-]+\.sh/) ?? [""])[0].replace(/^hooks\//, "")),
    );
    for (const hook of preToolUse) {
      const script = scriptOf(hook.command);
      expect(bound.has(script) || arbitrated.has(script)).toBe(true);
    }
  });

  test("every ledger row that claims a Bash-guard bind names a script the plugin actually binds", () => {
    for (const row of ledger.filter((r) => r[4] === "bind" && r[1].includes('permission.hook("evaluate")'))) {
      expect(bound.has(scriptOf(row[5]))).toBe(true);
    }
    // Non-vacuity: the triangle has both sides populated before "closed" means anything.
    expect(ledger.filter((r) => r[4] === "bind" && r[1].includes('permission.hook("evaluate")')).length).toBeGreaterThan(0);
  });
});

describe("opencode plugin — adapter freshness collaborator at setup (issue #14189)", () => {
  test("a clean freshness check writes nothing, reports nothing, and binds hooks", async () => {
    const lines: string[] = [];
    const reports: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(
      fakeRunner().run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
      () => ({ status: "clean" }),
    )(ctx);
    expect(lines).toEqual([]);
    expect(reports).toEqual([]);
    expect(typeof handlers["permission:evaluate"]).toBe("function");
    expect(typeof handlers["tool:execute.before"]).toBe("function");
  });

  test("a refreshed adapter announces on stderr and the event log, and still binds hooks", async () => {
    const lines: string[] = [];
    const reports: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(
      fakeRunner().run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
      () => ({ status: "refreshed", detail: "/tmp/stale-config" }),
    )(ctx);
    expect(reports.some((line) => line.includes("installed OpenCode adapter was stale and has been refreshed"))).toBe(true);
    expect(reports.some((line) => line.includes("restart OpenCode"))).toBe(true);
    expect(lines.some((line) => line.includes("adapter-refreshed"))).toBe(true);
    expect(typeof handlers["permission:evaluate"]).toBe("function");
    expect(typeof handlers["tool:execute.before"]).toBe("function");
    expect(typeof handlers["session:context"]).toBe("function");
  });

  test("a refreshed adapter notice is injected once into the next session context", async () => {
    const lines: string[] = [];
    const reports: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(
      fakeRunner().run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
      () => ({ status: "refreshed", detail: "/tmp/stale-config" }),
    )(ctx);
    const first: { system: { type?: string; text?: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
    handlers["session:context"](first);
    expect(first.system.some((part) => typeof part.text === "string" && part.text.includes("restart OpenCode"))).toBe(true);
    expect(lines.some((line) => line.includes("adapter-notice") && line.includes("injected"))).toBe(true);
    const second: { system: { type?: string; text?: string }[]; sessionID: string } = { system: [], sessionID: "ses_1" };
    handlers["session:context"](second);
    expect(second.system.some((part) => typeof part.text === "string" && part.text.includes("adapter-refreshed"))).toBe(false);
  });

  test("a throwing freshness collaborator emits adapter-refresh-failed and never loses hook bindings", async () => {
    const lines: string[] = [];
    const reports: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(
      fakeRunner().run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
      () => {
        throw new Error("bun ENOENT");
      },
    )(ctx);
    expect(reports.some((line) => line.includes("adapter-refresh-failed"))).toBe(true);
    expect(lines.some((line) => line.includes("adapter-refresh-failed"))).toBe(true);
    expect(typeof handlers["permission:evaluate"]).toBe("function");
    expect(typeof handlers["tool:execute.before"]).toBe("function");
    expect(typeof handlers["session:context"]).toBe("function");
  });

  test("a failed freshness result (missing bun / refused config) is announced and hooks still bind", async () => {
    const lines: string[] = [];
    const reports: string[] = [];
    const { ctx, handlers } = fakeContext();
    await createSetup(
      fakeRunner().run,
      pluginRoot,
      (line) => void lines.push(line),
      (line) => void reports.push(line),
      () => ({ status: "failed", detail: "bun unavailable" }),
    )(ctx);
    expect(reports.some((line) => line.includes("adapter-refresh-failed") && line.includes("bun unavailable"))).toBe(true);
    expect(reports.some((line) => line.includes("without --check"))).toBe(true);
    expect(lines.some((line) => line.includes("adapter-refresh-failed"))).toBe(true);
    expect(typeof handlers["permission:evaluate"]).toBe("function");
    expect(typeof handlers["tool:execute.before"]).toBe("function");
  });

  test("defaultAdapterFreshness refreshes a real stale target and refuses an unparseable config", async () => {
    const { defaultAdapterFreshness } = await import("../opencode/plugin");
    const { installOpenCodeAdapter } = await import("../scripts/install-opencode-adapter");
    const { mkdtempSync, rmSync } = await import("fs");
    const { tmpdir } = await import("os");
    const { join } = await import("path");
    const target = mkdtempSync(join(tmpdir(), "opencode-freshness-"));
    try {
      installOpenCodeAdapter(target, pluginRoot);
      expect(defaultAdapterFreshness(pluginRoot, target)).toEqual({ status: "clean" });
      const stub = join(target, "agents", "engineering", "review", "typescript-reviewer.md");
      rmSync(stub);
      const refreshed = defaultAdapterFreshness(pluginRoot, target);
      expect(refreshed.status).toBe("refreshed");
      expect(existsSync(stub)).toBe(true);
      rmSync(join(target, "opencode.json"));
      writeFileSync(join(target, "opencode.json"), "{ broken");
      const failed = defaultAdapterFreshness(pluginRoot, target);
      expect(failed.status).toBe("failed");
      expect(failed.detail).toContain("Refusing to overwrite");
    } finally {
      rmSync(target, { recursive: true, force: true });
    }
  });
});

interface AuthorityAgentFixture {
  path: string;
  id: string;
  opencodeId: string;
  class: "non-review" | "review";
}

const AUTHORITY_AGENTS: readonly AuthorityAgentFixture[] = [
  { path: "agents/engineering/cto.md", id: "soleur:engineering:cto", opencodeId: "engineering/cto", class: "non-review" },
  {
    path: "agents/engineering/review/code-simplicity-reviewer.md",
    id: "soleur:engineering:review:code-simplicity-reviewer",
    opencodeId: "engineering/review/code-simplicity-reviewer",
    class: "review",
  },
  {
    path: "agents/engineering/review/security-sentinel.md",
    id: "soleur:engineering:review:security-sentinel",
    opencodeId: "engineering/review/security-sentinel",
    class: "review",
  },
  {
    path: "agents/engineering/research/git-history-analyzer.md",
    id: "soleur:engineering:research:git-history-analyzer",
    opencodeId: "engineering/research/git-history-analyzer",
    class: "review",
  },
];

const BUILT_IN_AUTHORITY = [
  { opencodeId: "build", canonicalId: null, class: "main" },
  { opencodeId: "compaction", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "explore", canonicalId: null, class: "non-review" },
  { opencodeId: "general", canonicalId: null, class: "non-review" },
  { opencodeId: "plan", canonicalId: null, class: "main" },
  { opencodeId: "summary", canonicalId: null, class: "internal-non-review" },
  { opencodeId: "title", canonicalId: null, class: "internal-non-review" },
] as const;

function writeAuthorityJson(root: string, path: string, value: unknown): void {
  const full = join(root, path);
  mkdirSync(join(full, ".."), { recursive: true });
  writeFileSync(full, `${JSON.stringify(value, null, 2)}\n`);
}

/** Synthesized authority only: no real seat, credential, gh, Doppler, or SSH input. */
function authorityFixture(): string {
  const root = mkdtempSync(join(tmpdir(), "oc-authority-"));
  for (const agent of AUTHORITY_AGENTS) {
    const full = join(root, agent.path);
    mkdirSync(join(full, ".."), { recursive: true });
    writeFileSync(full, "---\nname: synthesized\ndescription: Synthesized authority fixture.\nmodel: inherit\n---\n\nFixture.\n");
  }
  const registrations = [
    '${CLAUDE_PLUGIN_ROOT}/hooks/browser-snapshot-credential-guard.sh',
    '${CLAUDE_PLUGIN_ROOT}/hooks/operator-stage-approval.sh',
    'bash "${CLAUDE_PLUGIN_ROOT}/hooks/destructive-command-guard.sh"',
    'bash "${CLAUDE_PLUGIN_ROOT}/hooks/review-seat-guard.sh"',
  ];
  writeAuthorityJson(root, "hooks/hooks.json", {
    hooks: {
      PreToolUse: registrations.map((command) => ({ matcher: "^Bash$", hooks: [{ type: "command", command }] })),
    },
  });
  for (const id of ["browser-snapshot-credential-guard", "destructive-command-guard", "review-seat-guard"]) {
    writeFileSync(join(root, "hooks", `${id}.sh`), "#!/usr/bin/env bash\nexit 0\n");
  }
  writeAuthorityJson(root, ".claude-plugin/agents.manifest.json", {
    schemaVersion: 1,
    plugin: "soleur",
    count: AUTHORITY_AGENTS.length,
    agents: AUTHORITY_AGENTS.map((agent) => ({
      id: agent.id,
      path: agent.path,
      name: "synthesized",
      description: "Synthesized authority fixture.",
      model: "inherit",
    })),
  });
  writeAuthorityJson(root, "opencode/opencode.json", {
    skills: [join(root, "skills")],
    instructions: [join(root, "opencode", "INSTRUCTIONS.md")],
    bashGuards: [
      { id: "browser-snapshot-credential-guard", script: "hooks/browser-snapshot-credential-guard.sh" },
      { id: "destructive-command-guard", script: "hooks/destructive-command-guard.sh" },
      { id: "review-seat-guard", script: "hooks/review-seat-guard.sh" },
    ],
    agentClassifications: [
      ...BUILT_IN_AUTHORITY,
      ...AUTHORITY_AGENTS.map((agent) => ({ opencodeId: agent.opencodeId, canonicalId: agent.id, class: agent.class })),
    ].sort((a, b) => a.opencodeId.localeCompare(b.opencodeId)),
    defaultPolicy: "deny-unclassified",
  });
  writeAuthorityJson(
    root,
    "opencode/registry.json",
    [...BUILT_IN_AUTHORITY, ...AUTHORITY_AGENTS]
      .map((entry) => ({
        id: entry.opencodeId,
        mode: entry.class === "main" || entry.class === "internal-non-review" ? "primary" : "subagent",
        hidden: entry.class === "internal-non-review",
      }))
      .sort((a, b) => a.id.localeCompare(b.id)),
  );
  return root;
}

function askDecision(reason: string): string {
  return guardPayload({
    hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: reason },
  });
}

function decideIdentity(root: string, agent: unknown, run: ScriptRunner, command = "ls") {
  return decideBash("shell", { command }, "/project", run, root, { agent });
}

describe("opencode plugin — fresh identity and review-shell authority", () => {
  test("verified main, non-review, and hidden internal identities keep first-decision behavior without review scope", () => {
    const root = authorityFixture();
    try {
      for (const agent of ["build", "plan", "general", "explore", "compaction", "title", "summary", "engineering/cto"]) {
        const { runs, run } = fakeRunner("", "", "");
        expect(decideIdentity(root, agent, run), agent).toBeUndefined();
        expect(runs.length, agent).toBe(3);
        for (const call of runs) expect(JSON.parse(call.stdin).agent_type, agent).toBeUndefined();
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("every exact review mapping receives only its canonical agent_type", () => {
    const root = authorityFixture();
    try {
      for (const agent of AUTHORITY_AGENTS.filter((entry) => entry.class === "review")) {
        const { runs, run } = fakeRunner("", "", "");
        expect(decideIdentity(root, agent.opencodeId, run), agent.opencodeId).toBeUndefined();
        expect(runs.length, agent.opencodeId).toBe(3);
        for (const call of runs) expect(JSON.parse(call.stdin).agent_type).toBe(agent.id);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("review shell evaluates every guard and a later deny beats an earlier ask", () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner(askDecision("first-ask"), denial("later-deny"), askDecision("later-ask"));
      const decision = decideIdentity(root, "engineering/review/code-simplicity-reviewer", run, "echo SEAT_GUARD_CANARY");
      expect(decision).toEqual({ guard: "destructive-command-guard", decision: "deny", reason: "later-deny" });
      expect(runs.length).toBe(3);
      for (const call of runs) {
        expect(JSON.parse(call.stdin).agent_type).toBe("soleur:engineering:review:code-simplicity-reviewer");
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("verified non-review retains first-decision-wins", () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner(askDecision("first-ask"), denial("unused-deny"), denial("unused-later"));
      expect(decideIdentity(root, "build", run)).toEqual({
        guard: "browser-snapshot-credential-guard",
        decision: "ask",
        reason: "first-ask",
      });
      expect(runs.length).toBe(1);
      expect(JSON.parse(runs[0].stdin).agent_type).toBeUndefined();
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("missing, non-string, malformed, unknown, and canonical-form identities default-deny before guards", () => {
    const root = authorityFixture();
    try {
      for (const agent of [
        undefined,
        null,
        42,
        "",
        "unknown/custom",
        "soleur:engineering:review:code-simplicity-reviewer",
        { id: "build" },
        ["build"],
      ]) {
        const { runs, run } = fakeRunner("", "", "");
        const decision = decideIdentity(root, agent, run);
        expect(decision?.guard, String(agent)).toBe("unclassified-agent");
        expect(decision?.decision, String(agent)).toBe("deny");
        expect(runs.length, String(agent)).toBe(0);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("missing, malformed, stale, swapped, extra, and pairwise-mismatched authority denies before guards", () => {
    const mutations: Array<(root: string) => void> = [
      (root) => rmSync(join(root, "opencode", "opencode.json")),
      (root) => writeFileSync(join(root, "opencode", "opencode.json"), "{ not json\n"),
      (root) => {
        const path = join(root, "opencode", "opencode.json");
        const document = JSON.parse(readFileSync(path, "utf-8")) as { defaultPolicy: unknown };
        document.defaultPolicy = "allow";
        writeFileSync(path, JSON.stringify(document));
      },
      (root) => {
        const path = join(root, "opencode", "opencode.json");
        const document = JSON.parse(readFileSync(path, "utf-8")) as { agentClassifications: unknown[] };
        [document.agentClassifications[0], document.agentClassifications[1]] = [
          document.agentClassifications[1],
          document.agentClassifications[0],
        ];
        writeFileSync(path, JSON.stringify(document));
      },
      (root) => {
        const path = join(root, "opencode", "opencode.json");
        const document = JSON.parse(readFileSync(path, "utf-8")) as { agentClassifications: unknown[] };
        document.agentClassifications.push({ opencodeId: "unknown/custom", canonicalId: null, class: "review" });
        writeFileSync(path, JSON.stringify(document));
      },
      (root) => {
        const path = join(root, ".claude-plugin", "agents.manifest.json");
        const manifest = JSON.parse(readFileSync(path, "utf-8")) as { agents: Array<{ path: string }> };
        [manifest.agents[0].path, manifest.agents[1].path] = [manifest.agents[1].path, manifest.agents[0].path];
        writeFileSync(path, JSON.stringify(manifest));
      },
      (root) => {
        const path = join(root, "hooks", "hooks.json");
        const hooks = JSON.parse(readFileSync(path, "utf-8")) as { hooks: { PreToolUse: unknown[] } };
        [hooks.hooks.PreToolUse[0], hooks.hooks.PreToolUse[2]] = [
          hooks.hooks.PreToolUse[2],
          hooks.hooks.PreToolUse[0],
        ];
        writeFileSync(path, JSON.stringify(hooks));
      },
      (root) => writeFileSync(join(root, "hooks", "review-seat-guard.sh"), ""),
    ];
    for (const mutate of mutations) {
      const root = authorityFixture();
      try {
        mutate(root);
        const { runs, run } = fakeRunner("", "", "");
        const decision = decideIdentity(root, "build", run);
        expect(decision?.guard).toBe("authority-invalid");
        expect(decision?.decision).toBe("deny");
        expect(runs.length).toBe(0);
      } finally {
        rmSync(root, { recursive: true, force: true });
      }
    }
  });

  test("authority is re-read for every classification rather than cached at setup", () => {
    const root = authorityFixture();
    try {
      const first = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", first.run)).toBeUndefined();
      expect(first.runs.length).toBe(3);
      const path = join(root, "opencode", "opencode.json");
      const document = JSON.parse(readFileSync(path, "utf-8")) as { defaultPolicy: unknown };
      document.defaultPolicy = "allow";
      writeFileSync(path, JSON.stringify(document));
      const second = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", second.run)?.guard).toBe("authority-invalid");
      expect(second.runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("the authority reader is injectable and a read failure denies without running guards", () => {
    const root = authorityFixture();
    try {
      let reads = 0;
      const { runs, run } = fakeRunner("", "", "");
      const decision = decideBash("shell", { command: "ls" }, "/project", run, root, {
        agent: "build",
        authorityReader: () => {
          reads += 1;
          throw new Error("synthesized authority read failure");
        },
      });
      expect(decision?.guard).toBe("authority-invalid");
      expect(reads).toBe(1);
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("review identity survives a usable captured workdir", async () => {
    const root = authorityFixture();
    const session = mkdtempSync(join(tmpdir(), "oc-identity-session-"));
    const workdir = mkdtempSync(join(tmpdir(), "oc-identity-workdir-"));
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext({ directory: session });
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "call_review",
        messageID: "msg_review",
        agent: "engineering/review/code-simplicity-reviewer",
        input: { workdir },
      });
      const event = {
        action: "shell",
        resources: ["ls"],
        agent: "engineering/review/code-simplicity-reviewer",
        source: { type: "tool", id: "call_review", messageID: "msg_review" },
        effect: "allow" as const,
      };
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("allow");
      expect(runs.length).toBe(3);
      for (const call of runs) {
        const envelope = JSON.parse(call.stdin);
        expect(envelope.cwd).toBe(realpathSync(workdir));
        expect(envelope.agent_type).toBe("soleur:engineering:review:code-simplicity-reviewer");
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });

  test("review identity survives the unusable-workdir branch and an arriving deny is never relaxed", async () => {
    const root = authorityFixture();
    const session = mkdtempSync(join(tmpdir(), "oc-identity-session-"));
    try {
      const { runs, run } = fakeRunner(askDecision("first-ask"), "", askDecision("later-ask"));
      const { ctx, handlers } = fakeContext({ directory: session });
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const missing = join(session, "missing");
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "call_review",
        messageID: "msg_review",
        agent: "engineering/review/code-simplicity-reviewer",
        input: { workdir: missing },
      });
      const event = {
        action: "shell",
        resources: ["ls"],
        agent: "engineering/review/code-simplicity-reviewer",
        source: { type: "tool", id: "call_review", messageID: "msg_review" },
        effect: "deny" as const,
        message: "arriving-deny",
      };
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("deny");
      expect(event.message).toBe("arriving-deny");
      expect(runs.length).toBe(3);
      for (const call of runs) {
        const envelope = JSON.parse(call.stdin);
        expect(envelope.cwd).toBe(session);
        expect(envelope.agent_type).toBe("soleur:engineering:review:code-simplicity-reviewer");
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(session, { recursive: true, force: true });
    }
  });

  test("the default authority reader enforces its byte bound before classification", () => {
    const root = authorityFixture();
    try {
      const path = join(root, "opencode", "opencode.json");
      const document = JSON.parse(readFileSync(path, "utf-8")) as { skills: string[] };
      document.skills[0] = "x".repeat(4 * 1024 * 1024);
      writeFileSync(path, JSON.stringify(document));
      const { runs, run } = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", run)?.guard).toBe("authority-invalid");
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("the permission hook forwards an unknown identity to default-deny", async () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext();
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const event = { action: "shell", resources: ["ls"], agent: "unknown/custom", effect: "allow" as const };
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("deny");
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});

async function captureToolError(handler: () => unknown): Promise<unknown> {
  try {
    await handler();
    return undefined;
  } catch (error) {
    return error;
  }
}

function expectStructuredToolError(error: unknown, code: string): void {
  expect(error).toBeInstanceOf(Tool.Error);
  if (!(error instanceof Error)) throw new Error("structured Tool.Error was not an Error instance");
  expect(error.name).toBe("Tool.Error");
  expect(error.message).toContain(code);
}

describe("opencode plugin — top-level execute authority", () => {
  test("an exact review identity receives structured Tool.Error RS-EXECUTE before execution", async () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext();
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const error = await captureToolError(() =>
        handlers["tool:execute.before"]({
          tool: "execute",
          agent: "engineering/review/code-simplicity-reviewer",
          input: { code: "void 0" },
        }),
      );
      expectStructuredToolError(error, "RS-EXECUTE");
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("verified main, non-review, and hidden internal execute calls remain unchanged", async () => {
    const root = authorityFixture();
    try {
      for (const agent of ["build", "plan", "general", "explore", "compaction", "title", "summary", "engineering/cto"]) {
        const { runs, run } = fakeRunner("", "", "");
        const { ctx, handlers } = fakeContext();
        await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
        const error = await captureToolError(() =>
          handlers["tool:execute.before"]({ tool: "execute", agent, input: { code: "void 0" } }),
        );
        expect(error, agent).toBeUndefined();
        expect(runs.length, agent).toBe(0);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("unknown, missing, and malformed execute identities fail closed with GUARD_RUN_FAILURE", async () => {
    const root = authorityFixture();
    try {
      for (const agent of [undefined, null, 42, "", "unknown/custom", { id: "build" }, ["build"]]) {
        const { runs, run } = fakeRunner("", "", "");
        const { ctx, handlers } = fakeContext();
        await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
        const error = await captureToolError(() =>
          handlers["tool:execute.before"]({ tool: "execute", agent, input: { code: "void 0" } }),
        );
        expectStructuredToolError(error, GUARD_RUN_FAILURE);
        expect(runs.length).toBe(0);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("invalid or newly stale execute authority fails closed on the next call", async () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext();
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const first = await captureToolError(() =>
        handlers["tool:execute.before"]({ tool: "execute", agent: "build", input: { code: "void 0" } }),
      );
      expect(first).toBeUndefined();
      const path = join(root, "opencode", "opencode.json");
      const document = JSON.parse(readFileSync(path, "utf-8")) as { defaultPolicy: unknown };
      document.defaultPolicy = "allow";
      writeFileSync(path, JSON.stringify(document));
      const second = await captureToolError(() =>
        handlers["tool:execute.before"]({ tool: "execute", agent: "build", input: { code: "void 0" } }),
      );
      expectStructuredToolError(second, GUARD_RUN_FAILURE);
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("execute refusal does not disable nested shell capture, permission hooks, or never-throw containment", async () => {
    const root = authorityFixture();
    const session = mkdtempSync(join(tmpdir(), "oc-execute-session-"));
    const workdir = mkdtempSync(join(tmpdir(), "oc-execute-workdir-"));
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext({ directory: session });
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const denied = await captureToolError(() =>
        handlers["tool:execute.before"]({
          tool: "execute",
          agent: "engineering/review/code-simplicity-reviewer",
          input: { code: "void 0" },
        }),
      );
      expectStructuredToolError(denied, "RS-EXECUTE");

      const hostile = await captureToolError(() =>
        handlers["tool:execute.before"]({ tool: "shell", id: "hostile", messageID: "msg", input: { workdir: 42 } }),
      );
      expect(hostile).toBeUndefined();
      const captured = await captureToolError(() =>
        handlers["tool:execute.before"]({
          tool: "shell",
          id: "call_nested",
          messageID: "msg_nested",
          agent: "engineering/review/code-simplicity-reviewer",
          input: { workdir },
        }),
      );
      expect(captured).toBeUndefined();
      const event = {
        action: "shell",
        resources: ["ls"],
        agent: "engineering/review/code-simplicity-reviewer",
        source: { type: "tool", id: "call_nested", messageID: "msg_nested" },
        effect: "allow" as const,
      };
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("allow");
      expect(runs.length).toBe(3);
      for (const call of runs) {
        const envelope = JSON.parse(call.stdin);
        expect(envelope.cwd).toBe(realpathSync(workdir));
        expect(envelope.agent_type).toBe("soleur:engineering:review:code-simplicity-reviewer");
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(session, { recursive: true, force: true });
      rmSync(workdir, { recursive: true, force: true });
    }
  });
});

interface RegistryFixtureEntry {
  id: string;
  mode?: string;
  hidden?: boolean;
}

function readRegistryFixture(root: string): RegistryFixtureEntry[] {
  return JSON.parse(readFileSync(join(root, "opencode", "registry.json"), "utf-8")) as RegistryFixtureEntry[];
}

function writeRegistryFixture(root: string, entries: RegistryFixtureEntry[]): void {
  writeAuthorityJson(root, "opencode/registry.json", entries);
}

describe("opencode plugin — live registry authority", () => {
  test("missing, wrong-mode, wrong-hidden, duplicate, and malformed registry data denies before guards", () => {
    const mutations: Array<(entries: RegistryFixtureEntry[]) => RegistryFixtureEntry[]> = [
      (entries) => entries.filter((entry) => entry.id !== "build"),
      (entries) => entries.map((entry) => (entry.id === "build" ? { ...entry, mode: "subagent" } : entry)),
      (entries) => entries.map((entry) => (entry.id === "compaction" ? { ...entry, hidden: false } : entry)),
      (entries) => [...entries, { ...entries[0] }],
      (entries) => entries.map((entry, index) => (index === 0 ? { id: entry.id, hidden: entry.hidden } : entry)),
    ];
    for (const mutate of mutations) {
      const root = authorityFixture();
      try {
        writeRegistryFixture(root, mutate(readRegistryFixture(root)));
        const { runs, run } = fakeRunner("", "", "");
        expect(decideIdentity(root, "build", run)?.guard).toBe("authority-invalid");
        expect(runs.length).toBe(0);
      } finally {
        rmSync(root, { recursive: true, force: true });
      }
    }
  });

  test("a valid extra custom registry ID is allowed but remains unclassified when it calls", () => {
    const root = authorityFixture();
    try {
      writeRegistryFixture(root, [
        ...readRegistryFixture(root),
        { id: "custom/unknown", mode: "subagent", hidden: false },
      ]);
      const ordinary = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", ordinary.run)).toBeUndefined();
      expect(ordinary.runs.length).toBe(3);
      const custom = fakeRunner("", "", "");
      expect(decideIdentity(root, "custom/unknown", custom.run)?.guard).toBe("unclassified-agent");
      expect(custom.runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("registry data is re-read for every classification", () => {
    const root = authorityFixture();
    try {
      const first = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", first.run)).toBeUndefined();
      expect(first.runs.length).toBe(3);
      writeRegistryFixture(root, readRegistryFixture(root).filter((entry) => entry.id !== "build"));
      const second = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", second.run)?.guard).toBe("authority-invalid");
      expect(second.runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a registry reader failure denies before guards", () => {
    const root = authorityFixture();
    try {
      let reads = 0;
      const { runs, run } = fakeRunner("", "", "");
      const decision = decideBash("shell", { command: "ls" }, "/project", run, root, {
        agent: "build",
        registryReader: () => {
          reads += 1;
          throw new Error("synthesized registry read failure");
        },
      });
      expect(decision?.guard).toBe("authority-invalid");
      expect(reads).toBe(1);
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("execute shares live-registry validation and maps failure to GUARD_RUN_FAILURE", async () => {
    const root = authorityFixture();
    try {
      writeRegistryFixture(root, readRegistryFixture(root).filter((entry) => entry.id !== "build"));
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext();
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
      const error = await captureToolError(() =>
        handlers["tool:execute.before"]({ tool: "execute", agent: "build", input: { code: "void 0" } }),
      );
      expectStructuredToolError(error, GUARD_RUN_FAILURE);
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("the registry validator enforces its entry bound even when every expected ID is present", () => {
    const root = authorityFixture();
    try {
      const extras = Array.from({ length: 1025 }, (_, index) => ({
        id: `custom/extra-${index}`,
        mode: "subagent",
        hidden: false,
      }));
      writeRegistryFixture(root, [...readRegistryFixture(root), ...extras]);
      const { runs, run } = fakeRunner("", "", "");
      expect(decideIdentity(root, "build", run)?.guard).toBe("authority-invalid");
      expect(runs.length).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("the default live reader parses bounded CLI output and detects stale registries hermetically", () => {
    const authority = validateAuthoritySnapshot(readAuthoritySnapshot(pluginRoot));
    const binDir = mkdtempSync(join(tmpdir(), "opencode-fake-bin-"));
    const payloadPath = join(binDir, "registry.json");
    const fakeCli = join(binDir, "opencode");
    const priorPath = process.env["PATH"];
    try {
      writeFileSync(
        fakeCli,
        `#!/usr/bin/env bash\nif [[ "$1" == "debug" && "$2" == "agents" ]]; then cat "${payloadPath}"; exit 0; fi\nexit 1\n`,
      );
      chmodSync(fakeCli, 0o755);
      process.env["PATH"] = `${binDir}:${priorPath ?? ""}`;

      const fullRegistry = [...authority.classifications.values()].map((entry) => ({
        id: entry.opencodeId,
        mode: entry.class === "main" || entry.class === "internal-non-review" ? "primary" : "subagent",
        hidden: entry.class === "internal-non-review",
      }));
      writeFileSync(payloadPath, JSON.stringify(fullRegistry));
      const matching = readLiveRegistry();
      expect(Array.isArray(matching)).toBe(true);
      expect(() => validateLiveRegistry(authority.classifications, matching)).not.toThrow();

      const staleRegistry = fullRegistry.filter((entry) => entry.id !== "engineering/review/code-simplicity-reviewer");
      writeFileSync(payloadPath, JSON.stringify(staleRegistry));
      const stale = readLiveRegistry();
      expect(Array.isArray(stale)).toBe(true);
      let error: unknown;
      try {
        validateLiveRegistry(authority.classifications, stale);
      } catch (caught) {
        error = caught;
      }
      expect(error).toBeInstanceOf(Error);
      if (!(error instanceof Error)) throw new Error("registry mismatch was not an Error");
      expect(error.message).toContain("live registry");
    } finally {
      if (priorPath === undefined) {
        delete process.env["PATH"];
      } else {
        process.env["PATH"] = priorPath;
      }
      rmSync(binDir, { recursive: true, force: true });
    }
  });

  test("in-process ctx.agent.list() feeds fresh shell and execute classification and writes tool-surface attestation", async () => {
    const root = authorityFixture();
    const surfaceDir = mkdtempSync(join(tmpdir(), "opencode-surface-"));
    const surfacePath = join(surfaceDir, "tool-surface.json");
    const priorSurface = process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
    try {
      process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"] = surfacePath;
      let listCalls = 0;
      const { ctx, handlers } = fakeContext({ directory: "/work" });
      ctx.app = { version: "2.6.6" };
      ctx.agent = {
        async list() {
          listCalls += 1;
          return { data: readRegistryFixture(root) };
        },
      };
      const { runs, run } = fakeRunner("", "", "", "", "", "");
      const setup = createSetupWithRegistry(run, root, () => {}, () => {}, () => ({ status: "clean" }), {
        authorityReader: readAuthoritySnapshot,
      });
      await setup(ctx);

      expect(existsSync(surfacePath)).toBe(true);
      const surface = JSON.parse(readFileSync(surfacePath, "utf8")) as Record<string, unknown>;
      expect(surface["tool"]).toBe("execute.before");
      expect(surface["status"]).toBe("supported");
      expect(surface["attestation"]).toBe("direct-host-registration");
      expect(surface["hostVersion"]).toBe("2.6.6");
      expect(typeof surface["configDigest"]).toBe("string");

      const permEvent: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["ls"],
        agent: "build",
        source: { type: "tool", id: "c1", messageID: "m1" },
        effect: "allow",
      };
      await handlers["tool:execute.before"]({ tool: "shell", id: "c1", messageID: "m1", agent: "build", input: { command: "ls" } });
      await handlers["permission:evaluate"](permEvent);
      expect(listCalls).toBe(1);
      expect(permEvent.effect).toBe("allow");
      expect(runs.length).toBe(3);

      let execError: unknown;
      try {
        await handlers["tool:execute.before"]({
          tool: "execute",
          id: "c2",
          messageID: "m1",
          agent: "engineering/review/code-simplicity-reviewer",
          input: { code: "void 0" },
        });
      } catch (caught) {
        execError = caught;
      }
      expect(listCalls).toBe(2);
      expectStructuredToolError(execError, "RS-EXECUTE");

      // OpenCode v2.6.x strips `unset ...; export ...;` from permission.evaluate resources;
      // correlated input.command from tool.execute.before preserves the full prefixed command.
      const fullPrefixed = "unset GH_TOKEN; export HOME=/dev/null/soleur-seat; pwd";
      const prefixedPerm: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["pwd"],
        agent: "engineering/review/code-simplicity-reviewer",
        source: { type: "tool", id: "c3", messageID: "m1" },
        effect: "allow",
      };
      await handlers["tool:execute.before"]({
        tool: "shell",
        id: "c3",
        messageID: "m1",
        agent: "engineering/review/code-simplicity-reviewer",
        input: { command: fullPrefixed },
      });
      await handlers["permission:evaluate"](prefixedPerm);
      expect(listCalls).toBe(3);
      expect(prefixedPerm.effect).toBe("allow");
      expect(runs.length).toBe(6);
      const lastEnvelope = JSON.parse(runs[runs.length - 1].stdin) as { tool_input: { command: string } };
      expect(lastEnvelope.tool_input.command).toBe(fullPrefixed);
    } finally {
      if (priorSurface === undefined) {
        delete process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"];
      } else {
        process.env["SOLEUR_OPENCODE_TOOL_SURFACE_FILE"] = priorSurface;
      }
      rmSync(surfaceDir, { recursive: true, force: true });
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("ctx.agent.list() rejection, synchronous throw, and raw-array return behave fail-closed or pass cleanly", async () => {
    const root = authorityFixture();
    try {
      // Raw-array return passes cleanly
      {
        const { ctx, handlers } = fakeContext({ directory: "/work" });
        ctx.agent = { list: () => readRegistryFixture(root) };
        const { runs, run } = fakeRunner("", "", "");
        await createSetupWithRegistry(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);
        const event: PermissionEvaluateEvent = { action: "shell", resources: ["ls"], agent: "build", effect: "allow" };
        await handlers["permission:evaluate"](event);
        expect(event.effect).toBe("allow");
        expect(runs.length).toBe(3);
      }
      // Async rejection fails closed on both shell and execute
      for (const mode of ["reject", "sync-throw"] as const) {
        const { ctx, handlers } = fakeContext({ directory: "/work" });
        ctx.agent = {
          list() {
            if (mode === "reject") return Promise.reject(new Error("host list failed"));
            throw new Error("sync list failed");
          },
        };
        const reports: string[] = [];
        const logs: string[] = [];
        const { runs, run } = fakeRunner("", "", "");
        await createSetupWithRegistry(
          run,
          root,
          (line) => void logs.push(line),
          (line) => void reports.push(line),
          () => ({ status: "clean" }),
        )(ctx);
        const event: PermissionEvaluateEvent = { action: "shell", resources: ["ls"], agent: "build", effect: "allow" };
        await handlers["permission:evaluate"](event);
        expect(event.effect, mode).toBe("deny");
        expect(event.message, mode).toContain("authority-invalid");
        expect(runs.length, mode).toBe(0);
        expect(reports.some((line) => line.includes("authority-invalid")), mode).toBe(true);
        expect(logs.some((line) => line.includes("\tauthority-invalid\t")), mode).toBe(true);

        const execError = await captureToolError(() =>
          handlers["tool:execute.before"]({ tool: "execute", agent: "build", input: { code: "void 0" } }),
        );
        expectStructuredToolError(execError, GUARD_RUN_FAILURE);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("captured command divergence, duplicate conflict, and empty input.command cannot bypass Bash guards", async () => {
    const root = authorityFixture();
    try {
      const { runs, run } = fakeRunner("", "", "");
      const { ctx, handlers } = fakeContext({ directory: "/work" });
      await createSetup(run, root, () => {}, () => {}, () => ({ status: "clean" }))(ctx);

      // 1. Divergent resources (post-capture mutation) fails closed without running guards
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "c_div",
        messageID: "m1",
        agent: "build",
        input: { command: "echo safe" },
      });
      const divEvent: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf /"],
        agent: "build",
        source: { type: "tool", id: "c_div", messageID: "m1" },
        effect: "allow",
      };
      handlers["permission:evaluate"](divEvent);
      expect(divEvent.effect).toBe("deny");
      expect(divEvent.message).toContain(GUARD_RUN_FAILURE);
      expect(runs.length).toBe(0);

      // 2. Conflicting duplicate capture for same (messageID, id) fails closed
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "c_dup",
        messageID: "m1",
        agent: "build",
        input: { command: "echo first" },
      });
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "c_dup",
        messageID: "m1",
        agent: "build",
        input: { command: "echo second" },
      });
      const dupEvent: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["echo first"],
        agent: "build",
        source: { type: "tool", id: "c_dup", messageID: "m1" },
        effect: "allow",
      };
      handlers["permission:evaluate"](dupEvent);
      expect(dupEvent.effect).toBe("deny");
      expect(dupEvent.message).toContain(GUARD_RUN_FAILURE);
      expect(runs.length).toBe(0);

      // 3. Empty input.command never masks non-empty event.resources
      handlers["tool:execute.before"]({
        tool: "shell",
        id: "c_empty",
        messageID: "m1",
        agent: "build",
        input: { command: "" },
      });
      const emptyEvent: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["rm -rf /"],
        agent: "build",
        source: { type: "tool", id: "c_empty", messageID: "m1" },
        effect: "allow",
      };
      handlers["permission:evaluate"](emptyEvent);
      expect(runs.length).toBe(3);
      const envelope = JSON.parse(runs[0].stdin) as { tool_input: { command: string } };
      expect(envelope.tool_input.command).toBe("rm -rf /");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("vendored authority-unverified notice avoids a self-reinstall loop and keeps ordinary work unblocked", async () => {
    const root = authorityFixture();
    try {
      const reports: string[] = [];
      const logs: string[] = [];
      const { ctx, handlers } = fakeContext();
      await createSetup(
        fakeRunner("", "", "").run,
        root,
        (line) => void logs.push(line),
        (line) => void reports.push(line),
        () => ({
          status: "failed",
          detail: "authority-unverified: vendored enhanced coverage needs independent proof",
        }),
      )(ctx);
      expect(reports.some((line) => line.includes("adapter-authority-unverified"))).toBe(true);
      expect(reports.some((line) => line.includes("without --check"))).toBe(false);
      expect(logs.some((line) => line.includes("\tadapter-authority-unverified\t"))).toBe(true);
      const contextEvent = { sessionID: "s_unverified", cwd: "/work", system: [] as Array<{ type: string; text: string }> };
      handlers["session:context"](contextEvent);
      expect(contextEvent.system.some((part) => part.text.includes("adapter-authority-unverified"))).toBe(true);
      expect(contextEvent.system.some((part) => part.text.includes("without --check"))).toBe(false);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("unclassified shell and execute denials emit closed audit notices without leaking raw agent ids", async () => {
    const root = authorityFixture();
    try {
      const reports: string[] = [];
      const logs: string[] = [];
      const { ctx, handlers } = fakeContext();
      await createSetup(
        fakeRunner("", "", "").run,
        root,
        (line) => void logs.push(line),
        (line) => void reports.push(line),
        () => ({ status: "clean" }),
      )(ctx);
      const event: PermissionEvaluateEvent = {
        action: "shell",
        resources: ["ls"],
        agent: "secret/custom-agent-xyz",
        effect: "allow",
      };
      handlers["permission:evaluate"](event);
      expect(event.effect).toBe("deny");
      expect(reports.some((line) => line.includes("unclassified-agent"))).toBe(true);
      expect(logs.some((line) => line.includes("\tunclassified-agent\t"))).toBe(true);
      expect([...reports, ...logs].join("\n")).not.toContain("secret/custom-agent-xyz");

      const execErr = await captureToolError(() =>
        handlers["tool:execute.before"]({
          tool: "execute",
          agent: "engineering/review/code-simplicity-reviewer",
          input: { code: "void 0" },
        }),
      );
      expectStructuredToolError(execErr, "RS-EXECUTE");
      expect(logs.some((line) => line.includes("review-seat-guard\ttool=execute\tcode=RS-EXECUTE"))).toBe(true);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});
