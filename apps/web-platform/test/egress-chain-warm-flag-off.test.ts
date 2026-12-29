// #11637 PR-3b2 Phase 6, F5 (CTO Phase 6 fork 6): the warm re-resolve re-reads the broker flag only while a chain is live and
// web access is still on. Definitively off disposes the chain alone (cause flag-off, keyed to the generation read before the
// flag read), never the forwarder; an unresolvable read, a dead chain or web access off never disposes on this path.
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  entitled: true as boolean,
  chain: undefined as undefined | { generation: number; state: string; cause: null; stage: null },
  flagOff: false as boolean | Error,
  flagReads: 0,
  dispose: vi.fn(),
  teardown: vi.fn(),
  revoked: vi.fn(),
}));

vi.mock("@/server/resolve-web-egress", () => ({
  resolveWebEgress: async () => h.entitled,
  resolveWebEgressStrict: async () => h.entitled,
}));
vi.mock("@/server/egress-forwarder", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/egress-forwarder")>()),
  egressForwarderWorkspaceId: () => "22222222-2222-4222-8222-222222222222",
  markEgressRevoked: h.revoked,
  teardownEgressForwarder: h.teardown,
}));
vi.mock("@/server/egress-chain", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/egress-chain")>()),
  egressChainStatus: () => h.chain,
  disposeEgressChain: h.dispose,
}));
vi.mock("@/server/credential-broker/b1-seam", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/credential-broker/b1-seam")>()),
  brokerFlagReadsOff: async () => {
    h.flagReads += 1;
    if (h.flagOff instanceof Error) throw h.flagOff;
    return h.flagOff;
  },
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: vi.fn(),
}));

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const { reResolveWarmWebEgress } = await import("@/server/cc-dispatcher");

beforeEach(() => {
  vi.clearAllMocks();
  h.entitled = true;
  h.chain = { generation: 7, state: "live", cause: null, stage: null };
  h.flagOff = false;
  h.flagReads = 0;
});

describe("F5: the warm re-resolve and the broker flag", () => {
  it("web on, chain live, flag definitively off: the chain alone is disposed, flag-off, at the generation read", async () => {
    h.flagOff = true;
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.dispose).toHaveBeenCalledTimes(1);
    expect(h.dispose).toHaveBeenCalledWith("conv-1", "flag-off", 7);
    expect(h.teardown).not.toHaveBeenCalled();
    expect(h.revoked).not.toHaveBeenCalled();
  });

  it("web on, chain live, flag still on (or unresolvable): nothing is disposed", async () => {
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.flagReads).toBe(1);
    expect(h.dispose).not.toHaveBeenCalled();
  });

  it("a throwing flag read is mirrored by the re-resolve's catch and disposes nothing", async () => {
    h.flagOff = new Error("flag service down");
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.dispose).not.toHaveBeenCalled();
    expect(h.teardown).not.toHaveBeenCalled();
  });

  it.each(["ended", "starting", "disposing"])("a %s chain: no flag read, nothing disposed", async (state) => {
    h.chain = { generation: 7, state, cause: null, stage: null };
    h.flagOff = true;
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.flagReads).toBe(0);
    expect(h.dispose).not.toHaveBeenCalled();
  });

  it("no chain at all (flag off at cold dispatch): no flag read, the forwarder untouched (zero spawns, identical env)", async () => {
    h.chain = undefined;
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.flagReads).toBe(0);
    expect(h.dispose).not.toHaveBeenCalled();
    expect(h.teardown).not.toHaveBeenCalled();
  });

  it("web access off: today's teardown (web-off), and no flag read", async () => {
    h.entitled = false;
    h.flagOff = true;
    await reResolveWarmWebEgress("u", "conv-1");
    expect(h.teardown).toHaveBeenCalledWith("conv-1", "web-off");
    expect(h.flagReads).toBe(0);
    expect(h.dispose).not.toHaveBeenCalled();
  });
});
