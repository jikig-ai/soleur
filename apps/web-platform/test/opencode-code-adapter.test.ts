import { mkdtempSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  OPENCODE_ENGINE_ID,
  createOpencodeAuthBoundary,
  createOpencodeCodeAdapter,
  createOpencodeRunTransport,
  sanitizeOpencodeError,
  translateOpencodeRunStream,
  validateOpencodeEvent,
  type OpencodeAuthProvider,
} from "@/server/opencode-code-adapter";
import type { OpencodeRoute } from "@/server/opencode-route-config";
import type { OpencodeRunProcess } from "@/server/opencode-launcher";

const provider = (mode: "byok" | "model1"): OpencodeAuthProvider => ({
  mode,
  acquire: vi.fn(async () => ({
    accessToken: `secret-${mode}`, expiresAt: Date.now() + 60_000,
    credentialSource: mode, providerId: "openai",
  })),
  refresh: vi.fn(async () => ({
    accessToken: `refreshed-${mode}`, expiresAt: Date.now() + 60_000,
    credentialSource: mode, providerId: "openai",
  })),
  logout: vi.fn(async () => undefined),
});

describe("OpenCode auth boundary (codex boundary mirror)", () => {
  it("keeps byok and model1 modes explicit and isolated", async () => {
    for (const mode of ["byok", "model1"] as const) {
      const p = provider(mode);
      const boundary = createOpencodeAuthBoundary(p);
      expect(OPENCODE_ENGINE_ID).toBe("opencode");
      expect(boundary.mode).toBe(mode);
      await expect(boundary.acquire()).resolves.toEqual(expect.objectContaining({ accessToken: `secret-${mode}` }));
    }
  });

  it("rejects a provider whose declared mode changes", async () => {
    const p = provider("byok");
    const boundary = createOpencodeAuthBoundary(p);
    (p as { mode: string }).mode = "model1";
    await expect(boundary.acquire()).rejects.toMatchObject({ code: "opencode_auth_mode_changed" });
    expect(p.acquire).not.toHaveBeenCalled();
  });

  it("fails closed for expired or empty leases", async () => {
    const p: OpencodeAuthProvider = {
      mode: "byok",
      acquire: vi.fn(async () => ({
        accessToken: "", expiresAt: Date.now() - 1, credentialSource: "byok" as const, providerId: "openai",
      })),
      refresh: vi.fn(), logout: vi.fn(),
    };
    await expect(createOpencodeAuthBoundary(p).acquire()).rejects.toMatchObject({ code: "opencode_credential_expired" });
  });
});

describe("OpenCode run JSON event translation", () => {
  it("translates step_start/text/step_finish into progress/text/usage in sequence", async () => {
    const lines = [
      JSON.stringify({ type: "step_start", sessionID: "ses_1", part: { id: "prt_1", type: "step-start" } }),
      JSON.stringify({ type: "text", sessionID: "ses_1", part: { id: "prt_2", type: "text", text: "hello" } }),
      JSON.stringify({ type: "step_finish", sessionID: "ses_1", part: { id: "prt_3", type: "step-finish", tokens: { input: 12, output: 8 }, cost: 0.04 } }),
    ];
    const events = [];
    for await (const e of translateOpencodeRunStream(lines, "run-1")) events.push(e);
    expect(events.map((e) => e.sequence)).toEqual([1, 2, 3]);
    expect(events[0].payload).toEqual({ type: "progress", message: "step_start" });
    expect(events[1].payload).toEqual({ type: "text", text: "hello" });
    expect(events[2].payload.type).toBe("usage");
    if (events[2].payload.type === "usage") {
      expect(events[2].payload.usage.native).toEqual([
        { unit: "input_tokens", value: 12 }, { unit: "output_tokens", value: 8 },
      ]);
      expect(events[2].payload.usage.cost).toEqual({ provenance: "reported", amount: 0.04, currency: "USD" });
    }
  });

  it("maps a terminal error event to a typed error payload and skips non-JSON noise", async () => {
    const lines = [
      "not json noise",
      JSON.stringify({ type: "error", sessionID: "ses_1", error: { message: "boom with sk-live-should-not-leak" } }),
    ];
    const events = [];
    for await (const e of translateOpencodeRunStream(lines, "run-1")) events.push(e);
    expect(events).toHaveLength(1);
    expect(events[0].payload).toEqual({ type: "error", code: "opencode_provider_error", retryable: false });
    expect(JSON.stringify(events)).not.toContain("sk-live");
  });

  it("validates events against the bound run", () => {
    const ev = { runId: "run-1", eventId: "e1", sequence: 1, payload: { type: "text", text: "ok" } as const };
    expect(validateOpencodeEvent(ev, "run-1")).toEqual(ev);
    expect(() => validateOpencodeEvent({ ...ev, runId: "run-2" }, "run-1"))
      .toThrowError(expect.objectContaining({ code: "opencode_event_invalid" }));
  });

  it("sanitizes errors without credential-shaped detail", () => {
    const err = sanitizeOpencodeError(Object.assign(new Error("failed sk-live-abcdef at https://api.example.test"), { code: "provider_timeout" }));
    expect(err.message).not.toContain("sk-live");
    expect(err).toMatchObject({ code: "provider_timeout" });
  });
});

describe("OpenCode run transport (fake launcher)", () => {
  let base: string;
  afterEach(() => { if (base) rmSync(base, { recursive: true, force: true }); });

  const fakeProc = (lines: string[], onKill?: () => void): OpencodeRunProcess => ({
    stdout: (async function* () { for (const l of lines) yield `${l}\n`; })(),
    kill: vi.fn(() => onKill?.()),
    onExit: () => () => undefined,
  });

  const route: OpencodeRoute = {
    routeId: "fixture", engineId: "opencode", providerId: "openai",
    modelId: "openai/gpt-fixture#default", billingModel: "byok",
    registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
    credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env", egressHosts: ["api.openai.com"],
  };

  it("start emits the FR7 route-decision before spawn and drives --session on continue", async () => {
    const order: string[] = [];
    const spawns: { args: readonly string[] }[] = [];
    const transport = createOpencodeRunTransport({
      route,
      tenantBase: () => { base = mkdtempSync(join(tmpdir(), "opencode-adapter-")); return base; },
      tenantKey: "tenant-1",
      onRouteDecision: (ev) => order.push(`decision:${ev.routeId}:${ev.dataClass}`),
      launcherFor: (args) => {
        order.push("spawn");
        spawns.push({ args });
        return { spawnRun: () => fakeProc([
          JSON.stringify({ type: "text", sessionID: "ses_9", part: { id: "p1", type: "text", text: "ok" } }),
        ]) } as never;
      },
      dataClass: "synthetic",
    });
    const lease = { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" };
    const events = [];
    for await (const e of transport.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] }, lease)) events.push(e);
    expect(events[0].payload).toEqual({ type: "text", text: "ok" });
    expect(order[0]).toBe("decision:fixture:synthetic");
    expect(order[1]).toBe("spawn");
    expect(spawns[0].args).toContain("-m");
    for await (const _e of transport.continue(
      { runId: "run-2" } as never,
      { resumeHandle: "ses_9", sessionId: "ses_9" },
      { text: "again", attachmentIds: [] },
      lease,
    )) { /* drain */ }
    expect(spawns[1].args).toContain("--session");
    expect(spawns[1].args[spawns[1].args.indexOf("--session") + 1]).toBe("ses_9");
    expect(spawns[1].args).not.toContain("--auto");
  });

  it("respondToApproval is typed-unsupported — approvals are never auto-granted", async () => {
    const transport = createOpencodeRunTransport({
      route, tenantBase: () => { base = mkdtempSync(join(tmpdir(), "opencode-adapter-")); return base; },
      tenantKey: "tenant-1", launcherFor: () => { throw new Error("must not spawn"); },
      dataClass: "synthetic",
    });
    await expect(transport.respondToApproval(
      { runId: "run-1" } as never, "req-1", "allow",
      { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok", providerId: "openai" },
    )).rejects.toMatchObject({ code: "opencode_approval_unsupported" });
  });

  it("erase deletes the per-tenant roots and confirms", async () => {
    const transport = createOpencodeRunTransport({
      route, tenantBase: () => { base = mkdtempSync(join(tmpdir(), "opencode-adapter-")); return base; },
      tenantKey: "tenant-erase", launcherFor: () => ({ spawnRun: () => fakeProc([]) }) as never,
      dataClass: "synthetic",
    });
    await expect(transport.erase(
      { runId: "run-1" } as never, { resumeHandle: "ses_1", sessionId: null },
      { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok", providerId: "openai" },
    )).resolves.toBe("confirmed");
  });
});

describe("OpenCode neutral adapter wrapper", () => {
  it("acquires a lease before transport start and validates sequence", async () => {
    const auth = createOpencodeAuthBoundary(provider("byok"));
    const transport = {
      start: vi.fn(async function* (_c: never, _i: never, lease: never) {
        expect(lease).toEqual(expect.objectContaining({ accessToken: "secret-byok" }));
        yield { runId: "run-1", eventId: "e1", sequence: 1, payload: { type: "text", text: "ok" } as const };
      }),
      continue: vi.fn(async function* () { yield* []; }),
      cancel: vi.fn().mockResolvedValue("requested" as const),
      reconcile: vi.fn().mockResolvedValue("running" as const),
      resumeFromCursor: vi.fn(async function* () { yield* []; }),
      respondToApproval: vi.fn().mockResolvedValue(undefined),
      erase: vi.fn().mockResolvedValue("confirmed" as const),
      dispose: vi.fn().mockResolvedValue(undefined),
    };
    const adapter = createOpencodeCodeAdapter(transport, auth);
    const events = [];
    for await (const e of adapter.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] })) events.push(e);
    expect(events).toHaveLength(1);
    expect(transport.start).toHaveBeenCalledOnce();
  });
});
