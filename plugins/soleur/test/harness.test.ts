import { describe, test, expect, beforeEach, afterEach } from "bun:test";
import {
  detectHarness,
  formatSkillInvocation,
  formatAgentSpawn,
  invokeSkill,
  spawnAgent,
  routingInstructions,
  pollInstructions,
  normalizeSkillName,
  normalizeAgentName,
} from "../lib/harness";
import { behindSyncInstructions } from "../lib/pr-merge-poll";

function env(overrides: Record<string, string | undefined>): NodeJS.ProcessEnv {
  const base: NodeJS.ProcessEnv = {};
  for (const [key, val] of Object.entries(overrides)) {
    if (val !== undefined) {
      base[key] = val;
    }
  }
  return base;
}

/** Snapshot and restore harness-related env vars between tests. */
let savedEnv: Record<string, string | undefined>;

beforeEach(() => {
  savedEnv = {
    CODEX_THREAD_ID: process.env.CODEX_THREAD_ID,
    CLAUDECODE: process.env.CLAUDECODE,
    GROK_HOME: process.env.GROK_HOME,
    GROK_AGENT: process.env.GROK_AGENT,
    GROK_DEFAULT_MODEL: process.env.GROK_DEFAULT_MODEL,
    GROK_SUBAGENTS: process.env.GROK_SUBAGENTS,
    DEVIN: process.env.DEVIN,
    DEVIN_HOME: process.env.DEVIN_HOME,
    // OpenCode injects these into every tool-spawned child (measurements.md §1.1). The suite
    // itself runs inside an OpenCode session, so without this sweep every arm below would
    // observe a live `OPENCODE=1` it never set.
    OPENCODE: process.env.OPENCODE,
    OPENCODE_SESSION_ID: process.env.OPENCODE_SESSION_ID,
    OPENCODE_TERMINAL: process.env.OPENCODE_TERMINAL,
    AI_AGENT: process.env.AI_AGENT,
    DSH_SOLEUR_RUNTIME: process.env.DSH_SOLEUR_RUNTIME,
    DSH_SOLEUR_PLUGIN_ROOT: process.env.DSH_SOLEUR_PLUGIN_ROOT,
    DSH_SESSION_ID: process.env.DSH_SESSION_ID,
    DSH_SHELL: process.env.DSH_SHELL,
    DSH_HOME: process.env.DSH_HOME,
    SOLEUR_DSH_RUNTIME: process.env.SOLEUR_DSH_RUNTIME,
    VIBE_SESSION: process.env.VIBE_SESSION,
    VIBE_HOME: process.env.VIBE_HOME,
  };
  delete process.env.CLAUDECODE;
  delete process.env.CODEX_THREAD_ID;
  delete process.env.GROK_HOME;
  delete process.env.GROK_AGENT;
  delete process.env.GROK_DEFAULT_MODEL;
  delete process.env.GROK_SUBAGENTS;
  delete process.env.DEVIN;
  delete process.env.DEVIN_HOME;
  delete process.env.OPENCODE;
  delete process.env.OPENCODE_SESSION_ID;
  delete process.env.OPENCODE_TERMINAL;
  delete process.env.AI_AGENT;
  delete process.env.DSH_SOLEUR_RUNTIME;
  delete process.env.DSH_SOLEUR_PLUGIN_ROOT;
  delete process.env.DSH_SESSION_ID;
  delete process.env.DSH_SHELL;
  delete process.env.DSH_HOME;
  delete process.env.SOLEUR_DSH_RUNTIME;
  delete process.env.VIBE_SESSION;
  delete process.env.VIBE_HOME;
});

afterEach(() => {
  for (const [key, val] of Object.entries(savedEnv)) {
    if (val === undefined) {
      delete process.env[key];
    } else {
      process.env[key] = val;
    }
  }
});

describe("detectHarness", () => {
  test("CLAUDECODE → claude", () => {
    expect(detectHarness(env({ CLAUDECODE: "1" }))).toBe("claude");
  });

  test("GROK_HOME → grok", () => {
    expect(detectHarness(env({ GROK_HOME: "/home/user/.grok" }))).toBe("grok");
  });

  test("GROK_AGENT → grok", () => {
    expect(detectHarness(env({ GROK_AGENT: "grok-build" }))).toBe("grok");
  });

  test("DEVIN → devin", () => {
    expect(detectHarness(env({ DEVIN: "1" }))).toBe("devin");
  });

  test("DEVIN_HOME → devin", () => {
    expect(detectHarness(env({ DEVIN_HOME: "/home/user/.devin" }))).toBe("devin");
  });

  test("CLAUDECODE wins over GROK_* when both set", () => {
    expect(
      detectHarness(env({ CLAUDECODE: "1", GROK_HOME: "/home/user/.grok" })),
    ).toBe("claude");
  });

  test("CLAUDECODE wins over DEVIN when both set", () => {
    expect(
      detectHarness(env({ CLAUDECODE: "1", DEVIN: "1" })),
    ).toBe("claude");
  });

  test("GROK wins over DEVIN when both set", () => {
    expect(
      detectHarness(env({ GROK_HOME: "/home/user/.grok", DEVIN: "1" })),
    ).toBe("grok");
  });

  test("empty env → unknown", () => {
    expect(detectHarness(env({}))).toBe("unknown");
  });

  test("slice 1 does not classify a cursor-shaped env", () => {
    expect(detectHarness(env({ CURSOR_AGENT: "1" }))).toBe("unknown");
    expect(detectHarness(env({ CLAUDECODE: "1", CURSOR_AGENT: "1" }))).toBe("claude");
  });

  test("OPENCODE → opencode", () => {
    expect(detectHarness(env({ OPENCODE: "1" }))).toBe("opencode");
  });

  test("the full measured marker set → opencode", () => {
    expect(
      detectHarness(
        env({
          OPENCODE: "1",
          OPENCODE_SESSION_ID: "ses_eb832230dffenhEfi6NEWvyp6P",
          OPENCODE_TERMINAL: "1",
          AI_AGENT: "opencode",
        }),
      ),
    ).toBe("opencode");
  });

  test("AI_AGENT alone does not classify — the name is generic (measurements §1.0 caveat)", () => {
    expect(detectHarness(env({ AI_AGENT: "opencode" }))).toBe("unknown");
  });

  test("a plain env stays unknown", () => {
    expect(detectHarness(env({ HOME: "/home/user" }))).toBe("unknown");
  });

  test("CLAUDECODE wins over OPENCODE (first position preserved)", () => {
    expect(detectHarness(env({ CLAUDECODE: "1", OPENCODE: "1" }))).toBe("claude");
  });

  test("OPENCODE wins over a config-path marker so a profile export cannot shadow it", () => {
    // §1.1 Ordering: GROK_HOME / DEVIN_HOME are installation paths a shell profile can export
    // into any session; they must not outrank a marker OpenCode injects itself.
    expect(detectHarness(env({ OPENCODE: "1", GROK_HOME: "/home/user/.grok" }))).toBe("opencode");
    expect(detectHarness(env({ OPENCODE: "1", DEVIN_HOME: "/home/user/.devin" }))).toBe("opencode");
  });

  test("DSH active runtime markers → dsh, while ambient DSH_HOME alone stays unknown", () => {
    expect(detectHarness(env({ DSH_SOLEUR_RUNTIME: "1" }))).toBe("dsh");
    expect(detectHarness(env({ SOLEUR_DSH_RUNTIME: "1" }))).toBe("dsh");
    expect(detectHarness(env({ DSH_SESSION_ID: "session-123" }))).toBe("dsh");
    expect(detectHarness(env({ DSH_SHELL: "1" }))).toBe("dsh");
    expect(detectHarness(env({ DSH_HOME: "/tmp/dsh-home" }))).toBe("unknown");
  });

  test("DSH precedence: CLAUDECODE and OPENCODE win over DSH, and DSH runtime wins over config-path markers", () => {
    expect(detectHarness(env({ CLAUDECODE: "1", DSH_SOLEUR_RUNTIME: "1" }))).toBe("claude");
    expect(detectHarness(env({ CLAUDECODE: "1", DSH_HOME: "/tmp/dsh" }))).toBe("claude");
    expect(detectHarness(env({ OPENCODE: "1", DSH_SOLEUR_RUNTIME: "1" }))).toBe("opencode");
    expect(detectHarness(env({ DSH_SESSION_ID: "session-123", GROK_HOME: "/home/user/.grok" }))).toBe("dsh");
    expect(detectHarness(env({ DSH_SHELL: "1", DEVIN_HOME: "/home/user/.devin" }))).toBe("dsh");
  });
});

describe("normalizeSkillName", () => {
  test("strips soleur: prefix", () => {
    expect(normalizeSkillName("soleur:one-shot")).toBe("one-shot");
    expect(normalizeSkillName("brainstorm")).toBe("brainstorm");
  });
});

describe("normalizeAgentName", () => {
  test("bare name passes through", () => {
    expect(normalizeAgentName("clo")).toBe("clo");
  });

  test("namespaced path gets soleur: prefix", () => {
    expect(normalizeAgentName("legal:clo")).toBe("soleur:legal:clo");
  });

  test("already qualified unchanged", () => {
    expect(normalizeAgentName("soleur:legal:clo")).toBe("soleur:legal:clo");
  });

  test("path-style agent resolves via registry", () => {
    expect(normalizeAgentName("engineering/review/security-sentinel")).toBe(
      "soleur:engineering:review:security-sentinel",
    );
  });
});

describe("formatSkillInvocation", () => {
  test("claude formats the operator-typed slash command with args", () => {
    process.env.CLAUDECODE = "1";
    expect(formatSkillInvocation("one-shot", "fix auth")).toBe("/soleur:one-shot fix auth");
    expect(formatSkillInvocation("plan")).toBe("/soleur:plan");
  });

  // Every arm must return something an operator can TYPE — that is the whole contract the
  // `operator-typed-render` blocks cite. A parenthetical display form satisfies no harness.
  test("no arm returns a non-typeable display form", () => {
    for (const [env, prefix] of [
      ["CLAUDECODE", "/soleur:"],
      ["GROK_HOME", "/"],
      ["CODEX_THREAD_ID", "$soleur:"],
      ["DEVIN", "/soleur:"],
      // OpenCode's form is the BARE id — an empty prefix is asserted explicitly below, and
      // `toContain("(args:")` still guards the display-form regression.
      ["OPENCODE", ""],
      ["DSH_SOLEUR_RUNTIME", "/"],
      ["VIBE_SESSION", "/soleur:"],
    ] as const) {
      for (const k of [
        "CLAUDECODE",
        "GROK_HOME",
        "CODEX_THREAD_ID",
        "DEVIN",
        "OPENCODE",
        "DSH_SOLEUR_RUNTIME",
        "VIBE_SESSION",
      ]) delete process.env[k];
      process.env[env] = "1";
      const out = formatSkillInvocation("plan", "#123");
      expect(out.startsWith(prefix)).toBe(true);
      expect(out).not.toContain("(args:");
    }
  });

  test("grok formats slash command", () => {
    process.env.GROK_HOME = "/home/user/.grok";
    expect(formatSkillInvocation("soleur:brainstorm", "add feature")).toBe(
      "/brainstorm add feature",
    );
    expect(formatSkillInvocation("plan")).toBe("/plan");
  });

  test("devin formats soleur: skill with args", () => {
    process.env.DEVIN = "1";
    expect(formatSkillInvocation("one-shot", "fix auth")).toBe(
      "/soleur:one-shot fix auth",
    );
    expect(formatSkillInvocation("brainstorm")).toBe("/soleur:brainstorm");
  });

  test("opencode formats the bare id — OpenCode's skill name must equal its directory name", () => {
    process.env.OPENCODE = "1";
    expect(formatSkillInvocation("soleur:plan")).toBe("plan");
    expect(formatSkillInvocation("plan", "-x")).toBe("plan -x");
    // A name already lacking the prefix is unchanged.
    expect(formatSkillInvocation("brainstorm")).toBe("brainstorm");
  });

  test("dsh formats /soleur-plan for plan (built-in /plan collision) and bare /<name> for others", () => {
    process.env.DSH_SOLEUR_RUNTIME = "1";
    expect(formatSkillInvocation("soleur:plan")).toBe("/soleur-plan");
    expect(formatSkillInvocation("plan", "add auth")).toBe("/soleur-plan add auth");
    expect(formatSkillInvocation("soleur:go", "fix bug")).toBe("/go fix bug");
    expect(formatSkillInvocation("brainstorm")).toBe("/brainstorm");
  });
});

describe("invokeSkill", () => {
  test("claude returns Skill tool invocation", () => {
    process.env.CLAUDECODE = "1";
    const inv = invokeSkill("one-shot", "fix bug");

    expect(inv.harness).toBe("claude");
    expect(inv.tool).toBe("Skill");
    expect(inv.command).toBe("soleur:one-shot");
    expect(inv.args).toBe("fix bug");
    expect(inv.instruction).toContain("Skill tool");
    expect(inv.instruction).toContain("Do NOT improvise");
  });

  test("grok returns slash_command invocation", () => {
    process.env.GROK_HOME = "/home/user/.grok";
    const inv = invokeSkill("drain-labeled-backlog", "--label security");

    expect(inv.harness).toBe("grok");
    expect(inv.tool).toBe("slash_command");
    expect(inv.command).toBe("/drain-labeled-backlog --label security");
    expect(inv.instruction).toMatch(/in this process/i);
    expect(inv.instruction).toContain("SKILL.md");
    expect(inv.instruction).not.toMatch(/do not read/i);
  });

  test("devin returns slash_command invocation", () => {
    process.env.DEVIN = "1";
    const inv = invokeSkill("one-shot", "fix bug");

    expect(inv.harness).toBe("devin");
    expect(inv.tool).toBe("slash_command");
    expect(inv.command).toBe("/soleur:one-shot fix bug");
    expect(inv.args).toBe("fix bug");
    expect(inv.instruction).toContain("/soleur:one-shot fix bug");
    expect(inv.instruction).toContain("slash command");
    expect(inv.instruction).toContain("Do NOT improvise");
  });

  test("one-shot invocation includes pipeline completion suffix", () => {
    process.env.GROK_HOME = "/home/user/.grok";
    const inv = invokeSkill("one-shot", "implement Phase F");
    expect(inv.instruction).toContain("<promise>DONE</promise>");
    expect(inv.instruction).toContain("Steps 0–8");
  });

  test("opencode loads the bare id and names the canonical SKILL.md", () => {
    process.env.OPENCODE = "1";
    const inv = invokeSkill("one-shot", "implement Phase F");

    expect(inv.harness).toBe("opencode");
    expect(inv.tool).toBe("skill");
    expect(inv.command).toBe("one-shot");
    expect(inv.args).toBe("implement Phase F");
    // The bare id is the registration key; the canonical file is how a bare id stays unambiguous.
    expect(inv.instruction).toContain("plugins/soleur/skills/one-shot/SKILL.md");
    expect(inv.instruction).not.toContain("soleur:one-shot");
    expect(inv.instruction).toContain("<promise>DONE</promise>");
  });

  test("dsh invokes the skill tool with bare kebab-case name (including plan)", () => {
    process.env.DSH_SOLEUR_RUNTIME = "1";
    const inv = invokeSkill("soleur:plan", "design api");

    expect(inv.harness).toBe("dsh");
    expect(inv.tool).toBe("skill");
    expect(inv.command).toBe("plan");
    expect(inv.args).toBe("design api");
    expect(inv.instruction).toContain("plugins/soleur/skills/plan/SKILL.md");
    expect(inv.instruction).toContain("skill");
  });
});

describe("spawnAgent", () => {
  test("claude uses Task tool", () => {
    process.env.CLAUDECODE = "1";
    const spawn = spawnAgent("clo", "Review issue #123");

    expect(spawn.harness).toBe("claude");
    expect(spawn.tool).toBe("Task");
    expect(spawn.agent).toBe("clo");
    expect(spawn.instruction).toContain("Task tool");
  });

  test("grok uses spawn_subagent with hyphenated filename-stem type", () => {
    process.env.GROK_HOME = "/home/user/.grok";
    delete process.env.CLAUDECODE;
    const spawn = spawnAgent("legal:clo", "Attestation for #456");

    expect(spawn.harness).toBe("grok");
    expect(spawn.tool).toBe("spawn_subagent");
    // Grok validates against .grok/agents/<stem>.md — colons must become hyphens.
    expect(spawn.agent).toBe("soleur-legal-clo");
    expect(spawn.instruction).toContain("spawn_subagent");
    expect(spawn.instruction).toContain("soleur-legal-clo");
    expect(spawn.instruction).toContain("soleur:legal:clo");
  });

  test("devin uses run_subagent", () => {
    process.env.DEVIN = "1";
    delete process.env.CLAUDECODE;
    delete process.env.GROK_HOME;
    const spawn = spawnAgent("clo", "Review issue #123");

    expect(spawn.harness).toBe("devin");
    expect(spawn.tool).toBe("run_subagent");
    expect(spawn.agent).toBe("soleur:legal:clo");
    expect(spawn.instruction).toContain("run_subagent");
    expect(spawn.prompt).toContain("devin/INSTRUCTIONS.md");
  });

  test("opencode uses the subagent tool with the path-derived agent id", () => {
    process.env.OPENCODE = "1";
    delete process.env.CLAUDECODE;
    const spawn = spawnAgent("soleur:engineering:cto", "Plan the migration");

    expect(spawn.harness).toBe("opencode");
    expect(spawn.tool).toBe("subagent");
    // The id IS the path: OpenCode ignores frontmatter `name:` (measurements §3.0). This field is
    // the actual spawn argument, so it is the guard that matters.
    expect(spawn.agent).toBe("engineering/cto");
    expect(spawn.instruction).toContain("subagent");
    // Measured wire name (§12.8). Calling it Claude's Task tool tells the model to reach for a
    // tool this harness does not have.
    expect(spawn.instruction).not.toContain("Task tool");
    expect(spawn.instruction).toContain("engineering/cto");
    expect(spawn.prompt).toContain("Plan the migration");
  });

  test("dsh uses the subagent tool with the canonical agent_preset id", () => {
    process.env.DSH_SOLEUR_RUNTIME = "1";
    const spawn = spawnAgent("soleur:engineering:cto", "Plan the migration");

    expect(spawn.harness).toBe("dsh");
    expect(spawn.tool).toBe("subagent");
    expect(spawn.agent).toBe("soleur:engineering:cto");
    expect(spawn.instruction).toContain("subagent");
    expect(spawn.instruction).toContain("agent_preset");
    expect(spawn.instruction).not.toContain("Task tool");
    expect(spawn.prompt).toContain("dsh/INSTRUCTIONS.md");
    expect(spawn.prompt).toContain("Plan the migration");
  });
});

describe("formatAgentSpawn", () => {
  test("claude mentions Task tool", () => {
    process.env.CLAUDECODE = "1";
    const text = formatAgentSpawn("clo", "prompt body");
    expect(text).toContain("Task tool");
    expect(text).toContain("prompt body");
  });

  test("grok mentions spawn_subagent with hyphen type", () => {
    process.env.GROK_HOME = "/home/user/.grok";
    delete process.env.CLAUDECODE;
    const text = formatAgentSpawn("legal:clo", "prompt body");
    expect(text).toContain("spawn_subagent");
    expect(text).toContain("soleur-legal-clo");
    expect(text).toContain("soleur:legal:clo");
  });

  test("devin mentions run_subagent", () => {
    process.env.DEVIN = "1";
    delete process.env.CLAUDECODE;
    delete process.env.GROK_HOME;
    const text = formatAgentSpawn("clo", "prompt body");
    expect(text).toContain("run_subagent");
    expect(text).toContain("prompt body");
  });

  test("opencode mentions the Task tool with the path id, not the registry id", () => {
    process.env.OPENCODE = "1";
    delete process.env.CLAUDECODE;
    const text = formatAgentSpawn("soleur:engineering:cto", "prompt body");
    expect(text).toContain("subagent");
    // The spawn ARGUMENT is the path form; the canonical id is named only for traceability,
    // mirroring the Grok arm's "spawn key; canonical id" shape.
    expect(text).toMatch(/subagent_type `engineering\/cto`/);
    expect(text).toContain("soleur:engineering:cto");
    expect(text).toContain("prompt body");
  });

  test("dsh formatAgentSpawn names subagent and agent_preset", () => {
    process.env.DSH_SOLEUR_RUNTIME = "1";
    const text = formatAgentSpawn("soleur:engineering:cto", "prompt body");
    expect(text).toContain("subagent");
    expect(text).toContain("agent_preset");
    expect(text).toContain("soleur:engineering:cto");
    expect(text).toContain("prompt body");
  });
});

describe("routingInstructions", () => {
  test("claude documents soleur: namespace", () => {
    const md = routingInstructions("claude");
    expect(md).toContain("soleur:<skill>");
    expect(md).toContain("/soleur:go");
    expect(md).toContain("Never improvise");
  });

  test("grok documents /go not /soleur:go and in-process SKILL.md Read", () => {
    const md = routingInstructions("grok");
    expect(md).toContain("/go");
    expect(md).toContain("**not** `/soleur:go`");
    expect(md).toContain("spawn_subagent");
    expect(md).toContain("Workflow fidelity");
    expect(md).toMatch(/in this process/i);
    expect(md).toContain("SKILL.md");
    expect(md).not.toMatch(/do not read/i);
  });

  test("devin documents /soleur:go and run_subagent", () => {
    const md = routingInstructions("devin");
    expect(md).toContain("/soleur:go");
    expect(md).toContain("/soleur:<skill>");
    expect(md).toContain("run_subagent");
    expect(md).toContain("devin/INSTRUCTIONS.md");
    expect(md).toContain("Workflow fidelity");
    expect(md).not.toContain("Skill tool");
  });

  test("unknown suggests grok inspect and does not invent grok --trust", () => {
    const md = routingInstructions("unknown");
    expect(md).toContain("grok inspect");
    expect(md).not.toMatch(/grok --trust/);
  });

  test("the unknown arm defaults to Claude conventions and names Claude's Tool tool, not OpenCode's", () => {
    // Collateral-edit pin (review fix, 2026-10-19): an OpenCode-scoped change once swept this
    // arm to `Agents: subagent.` while the same line still said "default to Claude conventions".
    const md = routingInstructions("unknown");
    expect(md).toContain("default to Claude conventions");
    expect(md).toContain("Agents: Task tool.");
    expect(md).not.toContain("Agents: subagent.");
  });

  test("opencode does not fall through to the unknown text", () => {
    const md = routingInstructions("opencode");
    expect(md).not.toContain("Harness: unknown");
    expect(md).not.toContain("default to Claude conventions");
    expect(md).toContain("Harness: OpenCode");
    expect(md).toContain("opencode/INSTRUCTIONS.md");
    expect(md).toContain("mode: subagent");
    expect(md).toContain("Workflow fidelity");
    // It must not name Claude's Skill tool as the mechanism — OpenCode's surface is the
    // built-in `skill` tool keyed on a bare id.
    expect(md).not.toContain("Skill tool");
  });

  test("dsh routingInstructions names /go, /soleur-plan, subagent, and dsh/INSTRUCTIONS.md", () => {
    const md = routingInstructions("dsh");
    expect(md).not.toContain("Harness: unknown");
    expect(md).toContain("Harness: DSH");
    expect(md).toContain("dsh/INSTRUCTIONS.md");
    expect(md).toContain("/soleur-plan");
    expect(md).toContain("subagent");
    expect(md).toContain("Workflow fidelity");
    expect(md).not.toContain("Skill tool");
    expect(md).not.toContain("Task tool");
  });

  test("cursor names /go and /soleur-plan and does not name claude tools", () => {
    const md = routingInstructions("cursor");
    expect(md).toContain("/go");
    expect(md).toContain("/sync");
    expect(md).toContain("/soleur-plan");
    expect(md).toContain("/soleur-help");
    expect(md).toContain("/soleur-review");
    expect(md).toContain("/soleur-engineering-cto");
    expect(md).not.toContain("/soleur-go");
    expect(md).not.toContain("/soleur:");
    expect(md).not.toContain("Skill");
    expect(md).not.toContain("Task");
    expect(md).not.toContain("run_subagent");
    expect(md).not.toContain("AwaitShell");
    expect(md).not.toContain("Stop hook");
    expect(md).toContain("canonical file");
    expect(md).toContain("does not classify the session as cursor");
    expect(md).toContain("does not run hooks");
  });
});

describe("pollInstructions", () => {
  test("every harness carries the queue-mode exception beside its BEHIND instruction (#9710)", () => {
    for (const h of ["claude", "grok", "codex", "devin", "opencode", "dsh", "vibe", "unknown"] as const) {
      expect(pollInstructions(h)).toContain("[ship.phase7.queue_wait]");
    }
  });

  test("grok documents AwaitShell merge-deploy polling and BEHIND resync", () => {
    const md = pollInstructions("grok");
    expect(md).toContain("AwaitShell");
    expect(md).toContain("/postmerge");
    expect(md).toContain("NEVER ask");
    expect(md).toContain("BEHIND");
    expect(md).toContain("sync-pr-behind.sh");
  });

  test("claude documents Monitor tool merge-deploy polling", () => {
    const md = pollInstructions("claude");
    expect(md).toContain("Monitor tool");
    expect(md).toContain("postmerge");
  });

  test("devin arms merge-deploy waits as a background run_subagent loop", () => {
    const md = pollInstructions("devin");
    expect(md).toContain("run_subagent");
    expect(md).toContain("exit-coded");
    expect(md).toContain("/soleur:postmerge");
    expect(md).toContain("NEVER ask");
    expect(md).toContain("BEHIND");
    expect(md).toContain("/soleur:ship");
    // The whole point of #8390's item 2: `devin/INSTRUCTIONS.md` measures that
    // `get_output` only READS a backgrounded shell and cannot wait on an event,
    // so naming it as the wait primitive tells a Devin session it is waiting
    // while nothing will ever wake it. Absence is the property; a `toContain`
    // on the replacement cannot express it.
    expect(md).not.toContain("get_output");
  });

  test("opencode poll names the measured shell tool, never Claude's bash tool", () => {
    const md = pollInstructions("opencode");
    expect(md).toContain("**shell** tool");
    expect(md).not.toContain("**bash** tool");
  });

  test("dsh poll names the measured bash tool and wait_agent / job_output", () => {
    const md = pollInstructions("dsh");
    expect(md).toContain("**bash** tool");
    expect(md).toContain("postmerge");
    expect(md).toContain("NEVER ask");
  });

  test("cursor poll is the behind-sync stop and names no wait tool", () => {
    const stop = behindSyncInstructions("cursor");
    expect(pollInstructions("cursor")).toBe(stop);
    expect(stop).not.toContain("CLAUDE_PLUGIN_ROOT");
    expect(stop).not.toContain("AwaitShell");
    expect(stop).not.toContain("run_subagent");
    expect(stop).toContain("or stop");
    expect(stop).toContain("harness that already has a wait");
    expect(stop).toContain("No wait primitive has been measured");
  });
});
