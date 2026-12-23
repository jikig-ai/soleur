// The real-path proof for the `shim-not-enforced` alert, with the real logger and the real reportSilentFallback; only the Sentry SDK
// is replaced by spies. An Error first argument would be captured by the logger's own mirror (feature=pino-mirror) and the tagged
// event dropped behind it, so a rule filtering on feature and op could never match (#8629 class).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const sentry = vi.hoisted(() => ({ captureMessage: vi.fn(), captureException: vi.fn(), addBreadcrumb: vi.fn() }));
vi.mock("@sentry/nextjs", async (orig) => ({ ...(await orig<typeof import("@sentry/nextjs")>()), ...sentry }));

import { AgentSessionsPausedError, createShimGate, SHIM_NOT_ENFORCED_OP } from "@/server/agent-shim-enforcement";
import { type AgentSandboxHardeningProbe, verifyAgentSandboxHardening } from "@/server/agent-runner-sandbox-config";
import { __resetMirrorDebounceForTests, reportSilentFallback } from "@/server/observability";

type Call = [string, { level?: string; tags?: Record<string, string>; extra?: Record<string, unknown> }];
const messages = (op: string) => (sentry.captureMessage.mock.calls as Call[]).filter(([, o]) => o?.tags?.op === op);
const probe = (over: Partial<AgentSandboxHardeningProbe>): AgentSandboxHardeningProbe => ({
  shimFault: null,
  shim: true,
  bpfPath: "/b",
  bpfBytes: 128,
  filter: true,
  unixdenyPath: "/u",
  unixdenyBytes: 160,
  unixdenyFilter: true,
  ok: true,
  ...over,
});

describe("shim-not-enforced over the real logger and the real reportSilentFallback", () => {
  beforeEach(() => {
    for (const f of Object.values(sentry)) f.mockClear();
    __resetMirrorDebounceForTests();
  });
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.useRealTimers();
  });

  it("a refusal is ONE tagged error message, and no exception beside it", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(createShimGate(() => "owner")).toThrow(AgentSessionsPausedError);
    const sent = messages(SHIM_NOT_ENFORCED_OP);
    expect(sent).toHaveLength(1);
    expect(sent[0][1]).toMatchObject({
      level: "error",
      tags: { feature: "agent-sandbox", op: SHIM_NOT_ENFORCED_OP, check: "owner" },
      extra: { phase: "refusal" },
    });
    expect(sentry.captureMessage).toHaveBeenCalledTimes(1);
    expect(sentry.captureException).not.toHaveBeenCalled();
  });

  it("the boot check sends the same event once, and no self-probe warning when only the settings file is wrong", () => {
    verifyAgentSandboxHardening(() => probe({ shimFault: "content", ok: false }));
    expect(messages(SHIM_NOT_ENFORCED_OP)).toHaveLength(1);
    expect(messages(SHIM_NOT_ENFORCED_OP)[0][1]).toMatchObject({ tags: { check: "content" }, extra: { phase: "boot" } });
    expect(messages("sandbox-hardening-selfprobe")).toHaveLength(0);
    expect(sentry.captureException).not.toHaveBeenCalled();
  });

  it("two independent boot faults are two events: a missing filter is not hidden behind the settings fault", () => {
    verifyAgentSandboxHardening(() => probe({ shimFault: "mode", filter: false, ok: false }));
    expect(messages(SHIM_NOT_ENFORCED_OP)).toHaveLength(1);
    expect(messages("sandbox-hardening-selfprobe")).toHaveLength(1);
  });

  it("a missing shim binary behind a valid settings file goes to the paged op too, not to the unpaged warning", () => {
    verifyAgentSandboxHardening(() => probe({ shim: false, ok: false }));
    expect(messages(SHIM_NOT_ENFORCED_OP).map(([, o]) => o.tags?.check)).toEqual(["shim_binary"]);
    expect(messages("sandbox-hardening-selfprobe")).toHaveLength(0);
  });

  // Sentry groups these events by message, and the rule mails per issue: one shared message would hide the second fault.
  it("two different faults carry two different messages, both inside the 5 minutes", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(createShimGate(() => "owner")).toThrow(AgentSessionsPausedError);
    expect(createShimGate(() => "extra_dir")).toThrow(AgentSessionsPausedError);
    const sent = messages(SHIM_NOT_ENFORCED_OP);
    expect(sent.map(([, o]) => o.tags?.check)).toEqual(["owner", "extra_dir"]);
    expect(new Set(sent.map(([text]) => text)).size).toBe(2);
  });

  it("the same fault throws every time but reports once per 5 minutes", () => {
    vi.stubEnv("NODE_ENV", "production");
    vi.useFakeTimers({ now: 1_000_000 });
    const gate = createShimGate(() => "content");
    for (const at of [1_000_000, 1_001_000, 1_299_999]) {
      vi.setSystemTime(at);
      expect(gate).toThrow(AgentSessionsPausedError);
    }
    expect(messages(SHIM_NOT_ENFORCED_OP)).toHaveLength(1);
    vi.setSystemTime(1_300_000);
    expect(gate).toThrow(AgentSessionsPausedError);
    expect(messages(SHIM_NOT_ENFORCED_OP)).toHaveLength(2);
  });

  it("CONTROL: an Error first argument does reach the logger's own mirror, so the absence above is a finding", () => {
    reportSilentFallback(new Error("boom"), { feature: "agent-sandbox", op: SHIM_NOT_ENFORCED_OP });
    const mirrored = (sentry.captureException.mock.calls as Array<[unknown, { tags?: Record<string, string> }?]>).filter(
      ([, o]) => o?.tags?.feature === "pino-mirror",
    );
    expect(mirrored.length).toBeGreaterThanOrEqual(1);
  });
});
