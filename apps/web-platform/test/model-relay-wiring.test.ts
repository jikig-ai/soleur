import { afterEach, describe, expect, it, vi } from "vitest";

const sdk = vi.hoisted(() => ({ query: vi.fn() }));
vi.mock("@anthropic-ai/claude-agent-sdk", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@anthropic-ai/claude-agent-sdk")>()),
  query: sdk.query,
}));

const obs = vi.hoisted(() => ({ mirrorWithDebounce: vi.fn(), reportSilentFallback: vi.fn() }));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  ...obs,
}));

import { buildAgentQueryOptions } from "@/server/agent-runner-query-options";
import { startModelRelay, stopModelRelay } from "@/server/model-relay";
import { brokerSessionNoProxy } from "@/server/credential-broker/b1-seam";
import { selectChapter } from "@/server/pdf-chapter-router";
import { noProxyMatches, WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";
import { resolveWorkspaceMode } from "@/server/workspace-mode";

const RELAY = /^http:\/\/127\.0\.0\.1:\d+$/;
const KEY = { credential: { value: "founder-credential", scheme: "api_key" }, tenantKey: "user-1" } as const;
const chapter = (title: string, startPage: number) => ({ title, startPage, endPage: startPage + 9 });

afterEach(async () => {
  await stopModelRelay();
  vi.unstubAllEnvs();
  sdk.query.mockReset();
  vi.clearAllMocks();
});

describe("every SDK launch uses the model relay", () => {
  it.each(["api_key", "oauth_token"] as const)("session options with a %s credential", async (scheme) => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    vi.stubEnv("ANTHROPIC_BASE_URL", "https://elsewhere.invalid");
    const opts = buildAgentQueryOptions({
      workspacePath: "/tmp/test-workspace",
      pluginPath: "/tmp/test-workspace/plugins/soleur",
      mode: resolveWorkspaceMode("command_center"),
      credential: { value: "dummy", scheme },
      serviceTokens: {},
      systemPrompt: "x",
      canUseTool: vi.fn(),
    } as unknown as Parameters<typeof buildAgentQueryOptions>[0]);
    expect(opts.env?.ANTHROPIC_BASE_URL).toMatch(RELAY);
  });

  it("the PDF chapter router, over an address in the server environment", async () => {
    await startModelRelay({ upstream: "http://127.0.0.1:9" });
    vi.stubEnv("ANTHROPIC_BASE_URL", "https://elsewhere.invalid");
    vi.stubEnv("PATH", "/usr/bin:/bin");
    sdk.query.mockReturnValue((async function* () {})());
    await selectChapter({
      ...KEY,
      question: "Which chapter covers retries?",
      outline: [chapter("One", 1), chapter("Two", 11)],
      conversationCostState: { totalCostUsd: 0, perConvCap: 1 },
    } as unknown as Parameters<typeof selectChapter>[0]);
    expect(sdk.query).toHaveBeenCalledTimes(1);
    const { env } = sdk.query.mock.calls[0][0].options;
    expect(env.ANTHROPIC_BASE_URL).toMatch(RELAY);
    expect(env.PATH).toBe("/usr/bin:/bin"); // from the short list of `buildAgentEnv`
  });

  it("the PDF chapter router starts nothing in production without the relay", async () => {
    vi.stubEnv("NODE_ENV", "production");
    const out = await selectChapter({
      ...KEY,
      question: "Which chapter covers retries?",
      outline: [chapter("One", 1), chapter("Two", 11)],
      conversationCostState: { totalCostUsd: 0, perConvCap: 1 },
    } as unknown as Parameters<typeof selectChapter>[0]);
    expect(out.kind).toBe("router-error");
    expect(sdk.query).not.toHaveBeenCalled();
    // The refusal reports itself; the router must not send a second event.
    expect(obs.mirrorWithDebounce).toHaveBeenCalledTimes(1);
    expect(obs.reportSilentFallback).not.toHaveBeenCalled();
  });

  it.each([
    ["a web-egress session", WEB_EGRESS_NO_PROXY],
    ["a broker session", brokerSessionNoProxy()],
  ])("%s reaches the relay directly, not through its egress proxy", (_name, noProxy) => {
    expect(noProxyMatches("127.0.0.1", noProxy)).toBe("127.0.0.1");
  });
});
