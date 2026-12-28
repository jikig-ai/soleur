import { describe, test, expect, beforeEach, afterEach } from "bun:test";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import {
  detectHarness,
  formatAgentSpawn,
  formatSkillInvocation,
  getLivenessCapabilities,
  invokeSkill,
  pollInstructions,
  routingInstructions,
  spawnAgent,
} from "../lib/harness";
import { GH_STDOUT_ONLY_READ } from "../lib/pr-merge-poll";
import { formatSkillRef, workflowFidelityInstructions } from "../lib/workflow-fidelity";
import { gitFixtureEnv } from "./lib/git-fixture-env";

const PLUGIN_ROOT = resolve(import.meta.dir, "..");

const HARNESS_ENV_KEYS = [
  "CLAUDECODE",
  "OPENCODE",
  "OPENCODE_SESSION_ID",
  "OPENCODE_TERMINAL",
  "AI_AGENT",
  "VIBE_SESSION",
  "VIBE_HOME",
  "DSH_SOLEUR_RUNTIME",
  "DSH_SOLEUR_PLUGIN_ROOT",
  "DSH_SESSION_ID",
  "DSH_SHELL",
  "DSH_HOME",
  "SOLEUR_DSH_RUNTIME",
  "ANTIGRAVITY_CLI",
  "AGY_VERSION",
  "GEMINI_CLI",
  "GROK_HOME",
  "GROK_AGENT",
  "GROK_DEFAULT_MODEL",
  "GROK_SUBAGENTS",
  "CODEX_THREAD_ID",
  "DEVIN",
  "DEVIN_HOME",
] as const;

let savedEnv: Record<string, string | undefined>;
const tempDirs: string[] = [];

beforeEach(() => {
  savedEnv = {};
  for (const key of HARNESS_ENV_KEYS) {
    savedEnv[key] = process.env[key];
    delete process.env[key];
  }
});

afterEach(() => {
  for (const key of HARNESS_ENV_KEYS) {
    const val = savedEnv[key];
    if (val === undefined) {
      delete process.env[key];
    } else {
      process.env[key] = val;
    }
  }
  for (const dir of tempDirs.splice(0)) {
    rmSync(dir, { recursive: true, force: true });
  }
});

describe("Mistral Vibe harness detection", () => {
  test("VIBE_SESSION=1 classifies as vibe", () => {
    expect(detectHarness({ VIBE_SESSION: "1" })).toBe("vibe");
  });

  test("VIBE_HOME alone does not classify as vibe (config-path marker), and clean live env does not false-positive on vibe argv paths", () => {
    expect(detectHarness({ VIBE_HOME: "/home/user/.vibe" })).toBe("unknown");
    // Even when running this file (`vibe-harness.test.ts`) inside a `*vibe*` worktree, clean process.env stays "unknown".
    expect(detectHarness()).toBe("unknown");
  });

  test("precedence: CLAUDECODE > OPENCODE > VIBE_SESSION > config-path/session markers", () => {
    expect(detectHarness({ CLAUDECODE: "1", VIBE_SESSION: "1" })).toBe("claude");
    expect(detectHarness({ OPENCODE: "1", VIBE_SESSION: "1" })).toBe("opencode");
    expect(detectHarness({ VIBE_SESSION: "1", GROK_HOME: "/home/user/.grok" })).toBe("vibe");
    expect(detectHarness({ VIBE_SESSION: "1", DEVIN_HOME: "/home/user/.devin" })).toBe("vibe");
    expect(detectHarness({ VIBE_SESSION: "1", ANTIGRAVITY_CLI: "1" })).toBe("vibe");
    expect(detectHarness({ VIBE_SESSION: "1", CODEX_THREAD_ID: "t-1" })).toBe("vibe");
  });
});

describe("Mistral Vibe skill and agent dispatch", () => {
  test("formatSkillInvocation returns typeable /soleur:<name> slash command", () => {
    process.env.VIBE_SESSION = "1";
    expect(formatSkillInvocation("soleur:one-shot", "fix auth")).toBe("/soleur:one-shot fix auth");
    expect(formatSkillInvocation("plan")).toBe("/soleur:plan");
  });

  test("invokeSkill returns skill tool with soleur:<name> command", () => {
    process.env.VIBE_SESSION = "1";
    const inv = invokeSkill("one-shot", "fix auth");
    expect(inv.harness).toBe("vibe");
    expect(inv.tool).toBe("skill");
    expect(inv.command).toBe("soleur:one-shot");
    expect(inv.args).toBe("fix auth");
    expect(inv.instruction).toContain("soleur:one-shot");
    expect(inv.instruction).toContain("<promise>DONE</promise>");
  });

  test("spawnAgent maps canonical agent id to Vibe task tool and soleur:<hyphen-stem>", () => {
    process.env.VIBE_SESSION = "1";
    const spawn = spawnAgent("soleur:engineering:cto", "Audit the architecture");
    expect(spawn.harness).toBe("vibe");
    expect(spawn.tool).toBe("task");
    expect(spawn.agent).toBe("soleur:engineering-cto");
    expect(spawn.prompt).toContain("vibe/INSTRUCTIONS.md");
    expect(spawn.prompt).toContain("Audit the architecture");
    expect(spawn.instruction).toContain("task");
    expect(spawn.instruction).toContain("soleur:engineering-cto");
    expect(spawn.instruction).not.toContain("Task tool");
    expect(() => spawnAgent("nonexistent-agent", "p")).toThrow(/Unknown or ambiguous/);
  });

  test("formatAgentSpawn names Vibe task tool and hyphenated subagent id", () => {
    process.env.VIBE_SESSION = "1";
    const md = formatAgentSpawn("soleur:engineering:review:security-sentinel", "Check PR");
    expect(md).toContain("task");
    expect(md).toContain("soleur:engineering-review-security-sentinel");
    expect(md).toContain("soleur:engineering:review:security-sentinel");
    expect(md).toContain("Check PR");
  });
});

describe("Mistral Vibe routing, polling, fidelity, and liveness", () => {
  test("pollInstructions embeds GH_STDOUT_ONLY_READ and queue_wait exception", () => {
    const md = pollInstructions("vibe");
    expect(md).toContain("Mistral Vibe");
    expect(md).toContain(GH_STDOUT_ONLY_READ);
    expect(md).toContain("[ship.phase7.queue_wait]");
    expect(md).toContain("/soleur:postmerge");
    expect(md).toContain("<promise>DONE</promise>");
    expect(md).toContain("advisory");
  });

  test("routingInstructions covers Vibe entry points, task tool, and instructions path", () => {
    const md = routingInstructions("vibe");
    expect(md).toContain("Harness: Mistral Vibe");
    expect(md).not.toContain("Harness: unknown");
    expect(md).toContain("vibe/INSTRUCTIONS.md");
    expect(md).toContain("/soleur:go");
    expect(md).toContain("task");
    expect(md).toContain("Workflow fidelity");
  });

  test("workflow-fidelity renders /soleur:<skill> for vibe", () => {
    expect(formatSkillRef("one-shot", "vibe")).toBe("/soleur:one-shot");
    expect(formatSkillRef("postmerge", "vibe")).toBe("/soleur:postmerge");
    const md = workflowFidelityInstructions("vibe");
    expect(md).toContain("`/soleur:one-shot`");
    expect(md).toContain("`/soleur:work`");
    expect(md).toContain("skill");
  });

  test("getLivenessCapabilities returns Vibe capability profile", () => {
    expect(getLivenessCapabilities("vibe")).toEqual({
      harness: "vibe",
      inBandNudge: false,
      asyncWait: true,
      childDiskHeartbeat: true,
      subagentHooks: false,
    });
  });
});

describe("Mistral Vibe shell integrations", () => {
  test("emit-decision.sh records harness=vibe when VIBE_SESSION=1", () => {
    const repo = mkdtempSync(join(tmpdir(), "vibe-emit-decision-"));
    tempDirs.push(repo);
    const gitInit = spawnSync("git", ["init", "-q", "-b", "main"], {
      cwd: repo,
      encoding: "utf-8",
      env: gitFixtureEnv(repo),
    });
    expect(gitInit.status).toBe(0);

    const emitArgs = [resolve(PLUGIN_ROOT, "scripts/emit-decision.sh"), "--event", "route_decision", "--label", "brainstorm"];
    const emit = spawnSync("bash", emitArgs, {
      cwd: repo,
      encoding: "utf-8",
      env: { PATH: process.env.PATH, HOME: repo, VIBE_SESSION: "1" },
    });
    expect(emit.status).toBe(0);
    const lines = readFileSync(join(repo, ".soleur/decisions.jsonl"), "utf-8").trim().split("\n");
    expect(lines.length).toBe(1);
    const rec = JSON.parse(lines[0]) as { harness: string; event: string; label: string };
    expect(rec.harness).toBe("vibe");
    expect(rec.event).toBe("route_decision");
    expect(rec.label).toBe("brainstorm");
  });

  test("operator-script.sh treats VIBE_SESSION=1 as an agent harness", () => {
    const lib = resolve(PLUGIN_ROOT, "scripts/lib/operator-script.sh");
    const inVibe = spawnSync("bash", ["-c", `source "$1" && soleur_op_in_agent_harness`, "--", lib], {
      encoding: "utf-8",
      env: { PATH: process.env.PATH, HOME: process.env.HOME, VIBE_SESSION: "1" },
    });
    expect(inVibe.status).toBe(0);

    const outside = spawnSync("bash", ["-c", `source "$1" && soleur_op_in_agent_harness`, "--", lib], {
      encoding: "utf-8",
      env: { PATH: process.env.PATH, HOME: process.env.HOME },
    });
    expect(outside.status).not.toBe(0);
  });

  test("seat-liveness.sh auto-detects vibe from VIBE_SESSION=1", () => {
    const runDir = mkdtempSync(join(tmpdir(), "vibe-seat-liveness-"));
    tempDirs.push(runDir);
    const seatCli = resolve(PLUGIN_ROOT, "scripts/seat-liveness.sh");
    const vibeEnv = { PATH: process.env.PATH, HOME: process.env.HOME, VIBE_SESSION: "1" };
    const initArgs = [seatCli, "init", "--run-dir", runDir, "--seat", "seat-vibe", "--role", "soleur:engineering:cto", "--now-ms", "1000000"];
    const init = spawnSync("bash", initArgs, { encoding: "utf-8", env: vibeEnv });
    expect(init.status).toBe(0);
    const seatJson = JSON.parse(readFileSync(join(runDir, "seats/seat-vibe.json"), "utf-8")) as {
      harness: string;
    };
    expect(seatJson.harness).toBe("vibe");

    // Non-nudge harness (vibe) respawns rather than nudging on truncated seat
    const truncArgs = [
      seatCli,
      "init",
      "--run-dir",
      runDir,
      "--seat",
      "seat-vibe-trunc",
      "--role",
      "soleur:engineering:cto",
      "--artifact-path",
      join(runDir, "missing.json"),
      "--now-ms",
      "1000000",
    ];
    const initTrunc = spawnSync("bash", truncArgs, { encoding: "utf-8", env: vibeEnv });
    expect(initTrunc.status).toBe(0);
    const sweepArgs = [seatCli, "sweep", "--run-dir", runDir, "--seat", "seat-vibe-trunc", "--now-ms", "1040000", "--exited", "true", "--exit-code", "0"];
    const sweep = spawnSync("bash", sweepArgs, { encoding: "utf-8", env: vibeEnv });
    expect(sweep.status).toBe(0);
    const dec = spawnSync("bash", [seatCli, "decide", "--run-dir", runDir, "--seat", "seat-vibe-trunc"], {
      encoding: "utf-8",
      env: vibeEnv,
    });
    expect(dec.status).toBe(0);
    expect(dec.stdout).toContain("action=respawn");
  });
});
