// The admin settings file is the only thing that makes the Claude CLI start the bwrap shim, and Bash keeps working without it. These
// rows prove that each single fault of that file refuses a production session, that a fault heals without a restart, and that nothing
// outside production changes. The wire to the alert is in shim-not-enforced-sentry-path.test.ts.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const obs = vi.hoisted(() => ({ reportSilentFallback: vi.fn(), warnSilentFallback: vi.fn() }));
vi.mock("@/server/observability", async (orig) => ({
  ...(await orig<typeof import("@/server/observability")>()),
  ...obs,
}));

import {
  AgentSessionsPausedError,
  checkShimSettings,
  createShimGate,
  type ShimSettingsFault,
  type ShimSettingsFs,
} from "@/server/agent-shim-enforcement";
import { buildAgentQueryOptions } from "@/server/agent-runner-query-options";
import { buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { sanitizeErrorForClient } from "@/server/error-sanitizer";
import { classifySandboxStartupError } from "@/server/sandbox-startup-classifier";
import { resolveWorkspaceMode } from "@/server/workspace-mode";

const DIR = "/etc/claude-code";
const FILE = `${DIR}/managed-settings.json`;
const COMMITTED = readFileSync(join(__dirname, "../infra/claude-managed-settings.json"), "utf8");
const PAUSED = "Agent sessions are paused because of a problem on our side. Nothing ran, and your work is safe. Please try again later.";

type Node = { uid: number; gid: number; mode: number; kind: "file" | "dir" | "link" };
interface Host {
  nodes: Record<string, Node>;
  text: string;
  writable: string[];
  /** Paths whose lstat fails with something other than ENOENT. */
  denied: string[];
}
/** The host as the image bakes it. */
const baked = (): Host => ({
  nodes: {
    [DIR]: { uid: 0, gid: 0, mode: 0o040755, kind: "dir" },
    [FILE]: { uid: 0, gid: 0, mode: 0o100444, kind: "file" },
  },
  text: COMMITTED,
  writable: [],
  denied: [],
});
const fsOf = (h: Host): ShimSettingsFs => ({
  lstat: (p) => {
    if (h.denied.includes(p)) throw Object.assign(new Error("EACCES"), { code: "EACCES" });
    const n = h.nodes[p];
    if (!n) throw Object.assign(new Error("ENOENT"), { code: "ENOENT" });
    return { uid: n.uid, gid: n.gid, mode: n.mode, isFile: () => n.kind === "file", isDirectory: () => n.kind === "dir" };
  },
  readFile: (p) => {
    if (!h.nodes[p]) throw Object.assign(new Error("ENOENT"), { code: "ENOENT" });
    return h.text;
  },
  writable: (p) => h.writable.includes(p),
});
const check = (change: (h: Host) => void = () => {}) => {
  const h = baked();
  change(h);
  return checkShimSettings(DIR, fsOf(h));
};

const FAULTS: Array<[string, ShimSettingsFault, (h: Host) => void]> = [
  ["the file is absent", "unreadable", (h) => delete h.nodes[FILE]],
  ["the directory is absent", "unreadable", (h) => delete h.nodes[DIR]],
  ["managed-settings.d cannot be examined", "unreadable", (h) => h.denied.push(`${DIR}/managed-settings.d`)],
  ["the file belongs to the server's user", "owner", (h) => (h.nodes[FILE].uid = 1001)],
  ["the file belongs to another group", "owner", (h) => (h.nodes[FILE].gid = 1001)],
  ["the directory belongs to the server's user", "owner", (h) => (h.nodes[DIR].uid = 1001)],
  ["the file is owner-writable", "mode", (h) => (h.nodes[FILE].mode = 0o100644)],
  ["the directory is world-writable", "mode", (h) => (h.nodes[DIR].mode = 0o040757)],
  ["the directory is group-writable", "mode", (h) => (h.nodes[DIR].mode = 0o040775)],
  ["the file is a symlink", "mode", (h) => (h.nodes[FILE].kind = "link")],
  ["this process can write the file despite its mode", "mode", (h) => h.writable.push(FILE)],
  ["this process can write the directory despite its mode", "mode", (h) => h.writable.push(DIR)],
  [
    "managed-settings.d exists",
    "extra_dir",
    (h) => (h.nodes[`${DIR}/managed-settings.d`] = { uid: 0, gid: 0, mode: 0o040755, kind: "dir" }),
  ],
  ["it names the system bwrap", "content", (h) => (h.text = '{"sandbox":{"bwrapPath":"/usr/bin/bwrap"}}')],
  ["it has no bwrapPath", "content", (h) => (h.text = '{"sandbox":{}}')],
  ["it carries another setting", "content", (h) => (h.text = '{"sandbox":{"bwrapPath":"/usr/local/bin/bwrap"},"hooks":{}}')],
  ["it is not JSON", "content", (h) => (h.text = "{")],
  ["it is empty", "content", (h) => (h.text = "")],
];

describe("checkShimSettings", () => {
  it("accepts the committed file as the image bakes it", () => {
    expect(check()).toBeNull();
  });

  it("MUST-PASS: the same JSON with other whitespace is the same setting", () => {
    expect(check((h) => (h.text = JSON.stringify(JSON.parse(COMMITTED), null, 4) + "\n\n"))).toBeNull();
  });

  it.each(FAULTS)("%s -> %s", (_label, fault, change) => {
    expect(check(change)).toBe(fault);
  });
});

describe("createShimGate", () => {
  beforeEach(() => {
    vi.stubEnv("NODE_ENV", "production");
    obs.reportSilentFallback.mockClear();
  });
  afterEach(() => vi.unstubAllEnvs());

  it.each(FAULTS)("in production, %s: refused, and the report names %s", (_label, fault, change) => {
    const gate = createShimGate(() => check(change));
    expect(gate).toThrow(AgentSessionsPausedError);
    expect(obs.reportSilentFallback).toHaveBeenCalledTimes(1);
    const [first, opts] = obs.reportSilentFallback.mock.calls[0];
    expect(first).toBeNull();
    expect(opts).toMatchObject({ feature: "agent-sandbox", op: "shim-not-enforced", tags: { check: fault } });
  });

  it("outside production it neither measures nor refuses", () => {
    vi.stubEnv("NODE_ENV", "development");
    const measure = vi.fn((): ShimSettingsFault | null => "unreadable");
    expect(createShimGate(measure)).not.toThrow();
    expect(measure).not.toHaveBeenCalled();
  });

  it("a later good read lifts the refusal, and only the pass is remembered", () => {
    const results: Array<ShimSettingsFault | null> = ["unreadable", "unreadable", null];
    const measure = vi.fn(() => results.shift() ?? null);
    const gate = createShimGate(measure);
    expect(gate).toThrow(AgentSessionsPausedError);
    expect(gate).toThrow(AgentSessionsPausedError);
    expect(gate).not.toThrow();
    expect(gate).not.toThrow();
    expect(measure).toHaveBeenCalledTimes(3);
  });

  it("every refusal throws, but reports at most once per 5 minutes", () => {
    let now = 1_000;
    const gate = createShimGate(() => "content", () => now);
    for (const at of [1_000, 2_000, 300_999]) {
      now = at;
      expect(gate).toThrow(AgentSessionsPausedError);
    }
    expect(obs.reportSilentFallback).toHaveBeenCalledTimes(1);
    now = 301_000;
    expect(gate).toThrow(AgentSessionsPausedError);
    expect(obs.reportSilentFallback).toHaveBeenCalledTimes(2);
  });
});

describe("the refusal message", () => {
  it("is the agreed copy, survives the sanitizer, and is not mistaken for a sandbox start failure", () => {
    const err = new AgentSessionsPausedError("mode");
    expect(err.message).toBe(PAUSED);
    expect(err.message).not.toMatch(/bwrap|unshare|seccomp/i);
    expect(sanitizeErrorForClient(err)).toBe(PAUSED);
    expect(classifySandboxStartupError(err).sandboxKind).toBe("other");
  });
});

describe("the wire into session options", () => {
  const args = {
    workspacePath: "/tmp/test-workspace",
    pluginPath: "/tmp/test-workspace/plugins/soleur",
    mode: resolveWorkspaceMode("command_center"),
    credential: { value: "sk-test", scheme: "api_key" as const },
    serviceTokens: {} as Record<string, string>,
    systemPrompt: "x",
    canUseTool: (async () => ({ behavior: "allow" as const, updatedInput: {} })) as never,
  };
  afterEach(() => vi.unstubAllEnvs());

  // This machine has no such file, which is the fault under test. A host that has a valid one would make the row vacuous.
  it("buildAgentQueryOptions refuses in production when this host does not enforce the shim", () => {
    expect(checkShimSettings()).not.toBeNull();
    vi.stubEnv("NODE_ENV", "production");
    expect(() => buildAgentQueryOptions(args)).toThrow(AgentSessionsPausedError);
  });

  it("the same call succeeds outside production", () => {
    expect(() => buildAgentQueryOptions(args)).not.toThrow();
  });

  it("buildAgentSandboxConfig is not gated in production: OpenCode sessions use it without the Claude CLI", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(buildAgentSandboxConfig("/tmp/test-workspace")).toMatchObject({ enabled: true });
  });
});
