import { existsSync, mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  createOpencodeAuthBoundary,
  createOpencodeCodeAdapter,
  createOpencodeRunTransport,
  createOpencodeRunTransportForTest,
  isOpencodeCodeAdapter,
  sanitizeOpencodeError,
  translateOpencodeRunStream,
  validateOpencodeEvent,
  type OpencodeAuthProvider,
} from "@/server/opencode-code-adapter";
import { OPENCODE_ENGINE_ID, resolveOpencodeRouteForTest, type OpencodeRoute } from "@/server/opencode-route-config";
import { createOpencodeTenantRoots, type OpencodeRunProcess } from "@/server/opencode-launcher";
import { buildOpencodeSandboxConfig } from "@/server/opencode-conversation-dispatch";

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
    for await (const e of translateOpencodeRunStream(lines.map((l) => `${l}\n`), "run-1")) events.push(e);
    expect(events.map((e) => e.sequence)).toEqual([1, 2, 3]);
    expect(events[0].payload).toEqual({ type: "progress", message: "step_start" });
    expect(events[1].payload).toEqual({ type: "text", text: "hello" });
    expect(events[2].payload.type).toBe("usage");
    if (events[2].payload.type === "usage") {
      expect(events[2].payload.usage.native).toEqual([
        { unit: "input_tokens", value: 12 },
        { unit: "output_tokens", value: 8 },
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
    for await (const e of translateOpencodeRunStream(lines.map((l) => `${l}\n`), "run-1")) events.push(e);
    expect(events).toHaveLength(1);
    expect(events[0].payload).toEqual({ type: "error", code: "opencode_provider_error", retryable: false });
    expect(JSON.stringify(events)).not.toContain("sk-live");
  });

  it("chunk-split: a record split across chunk boundaries parses whole (#14179)", async () => {
    const whole = JSON.stringify({ type: "text", sessionID: "ses_1", part: { id: "p1", type: "text", text: "hello" } });
    const chunks = [whole.slice(0, 17), whole.slice(17, 41), `${whole.slice(41)}\n`];
    const events = [];
    for await (const e of translateOpencodeRunStream(chunks, "run-1")) events.push(e);
    expect(events).toHaveLength(1);
    expect(events[0].payload).toEqual({ type: "text", text: "hello" });
  });

  it("null/non-object JSON lines are typed skips — no throw (#14179)", async () => {
    const lines = [
      "null\n",
      "42\n",
      '"a string"\n',
      "true\n",
      "[1,2]\n",
      `${JSON.stringify({ type: "text", part: { id: "p9", type: "text", text: "ok" } })}\n`,
    ];
    const events = [];
    for await (const e of translateOpencodeRunStream(lines.map((l) => `${l}\n`), "run-1")) events.push(e);
    expect(events).toHaveLength(1);
    expect(events[0].payload).toEqual({ type: "text", text: "ok" });
  });

  it("#14182 runaway line hits the cap: typed overflow event + diagnostic, buffer reset, next valid line still translates", async () => {
    const diags: unknown[] = [];
    const valid = JSON.stringify({ type: "text", part: { id: "p9", type: "text", text: "after" } });
    const chunks = ["x".repeat(64), "y".repeat(64), "\n", `${valid}\n`];
    const events = [];
    for await (const e of translateOpencodeRunStream(chunks, "run-1", {
      maxLineChars: 100,
      onDiagnostic: (err, extra) => diags.push({ err, extra }),
    })) events.push(e);
    expect(events).toHaveLength(2);
    expect(events[0].payload).toEqual({ type: "error", code: "opencode_stream_overflow", retryable: false });
    expect(events[1].payload).toEqual({ type: "text", text: "after" });
    expect(diags.some((d) => (d as { extra: { reason?: string } }).extra.reason === "line_too_long")).toBe(true);
  });

  it("#14182 negative/non-finite token+cost numerics clamp to finite >=0 (cost unavailable when non-finite)", async () => {
    const lines = [
      JSON.stringify({ type: "step_finish", part: { id: "p1", tokens: { input: -5, output: "x" }, cost: -2 } }),
    ];
    const events = [];
    for await (const e of translateOpencodeRunStream(lines.map((l) => `${l}\n`), "run-1", { onDiagnostic: () => undefined })) events.push(e);
    expect(events[0].payload.type).toBe("usage");
    if (events[0].payload.type === "usage") {
      expect(events[0].payload.usage.native).toEqual([
        { unit: "input_tokens", value: 0 },
        { unit: "output_tokens", value: 0 },
      ]);
      expect(events[0].payload.usage.cost).toEqual({ provenance: "reported", amount: 0, currency: "USD" });
    }
  });

  it("#14182 unknown records report via the diagnostic seam (no silent drop, no line content)", async () => {
    const diags: { extra: Record<string, unknown> }[] = [];
    const lines = [`${JSON.stringify({ type: "retry", part: { id: "p1" } })}\n`];
    const events = [];
    for await (const e of translateOpencodeRunStream(lines, "run-1", { onDiagnostic: (_err, extra) => diags.push({ extra }) })) events.push(e);
    expect(events).toHaveLength(0);
    expect(diags).toEqual([expect.objectContaining({ extra: expect.objectContaining({ reason: "unknown_record_type", recordType: "retry" }) })]);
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
    whenExit: async () => ({ kind: "exit" as const, code: 0, signal: null }),
  });

  // Updated for #14177: transport routes are proxy-shape (env shape fails
  // closed at spawn until a gauntlet record exists).
  const route: OpencodeRoute = {
    routeId: "fixture", engineId: "opencode", providerId: "openai",
    modelId: "openai/gpt-synthetic#default", billingModel: "byok",
    registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
    credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
    proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  };

  const lease = { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" };

  // #14228: transport construction requires a branded sandboxConfig —
  // build one bound to the test's stable tenant base/key.
  const sandboxFor = (baseDir: string, key: string) =>
    buildOpencodeSandboxConfig(join(baseDir, "ws-own"), { tenantBase: baseDir, tenantKey: key });

  // #14182: transport takes a resolver-minted branded verdict, not a route.
  const verdictOf = (r: OpencodeRoute) => {
    const res = resolveOpencodeRouteForTest([r], {
      providerId: r.providerId, modelId: r.modelId, billingModel: r.billingModel,
      euTenant: false, capWithinLimit: true,
    });
    if (!res.ok) throw new Error(`fixture route denied: ${res.reason}`);
    return res;
  };

  it("start emits the FR7 route-decision before spawn and drives --session on continue", async () => {
    const order: string[] = [];
    const spawns: { args: readonly string[] }[] = [];
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const transport = createOpencodeRunTransportForTest({
      verdict: verdictOf(route),
      tenantBase: () => base,
      tenantKey: "tenant-1",
      sandboxConfig: sandboxFor(base, "tenant-1"),
      onRouteDecision: (ev) => order.push(`decision:${ev.routeId}:${ev.dataClass}:${ev.enabled}`),
      launcherFor: (args) => {
        order.push("spawn");
        spawns.push({ args });
        return { spawnRun: () => fakeProc([
          JSON.stringify({ type: "text", sessionID: "ses_9", part: { id: "p1", type: "text", text: "ok" } }),
        ]) } as never;
      },
      dataClass: "synthetic",
    });
    const events = [];
    for await (const e of transport.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] }, lease)) events.push(e);
    expect(events[0].payload).toEqual({ type: "text", text: "ok" });
    expect(order[0]).toBe("decision:fixture:synthetic:true");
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

  it("env-shape route refuses at the resolver; a forged env verdict refuses at spawn typed, zero spawns (#14177/#14182)", async () => {
    const envRoute = { ...route, credentialShape: "env" as const, proxyBaseUrl: undefined };
    // The resolver is the Guard-1 gate: env shape never mints a verdict.
    expect(resolveOpencodeRouteForTest([envRoute], {
      providerId: envRoute.providerId, modelId: envRoute.modelId, billingModel: envRoute.billingModel,
      euTenant: false, capWithinLimit: true,
    })).toMatchObject({ ok: false, reason: "credential_shape_env" });
    // A caller-fabricated verdict wrapping the env route is not branded:
    // spawn re-checks the brand and refuses before any launcher call.
    const decisions: unknown[] = [];
    const launcherFor = vi.fn(() => { throw new Error("must not spawn"); });
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const transport = createOpencodeRunTransportForTest({
      verdict: { ok: true, route: envRoute } as never,
      tenantBase: () => base,
      tenantKey: "tenant-1",
      sandboxConfig: sandboxFor(base, "tenant-1"),
      onRouteDecision: (ev) => decisions.push(ev),
      launcherFor,
      dataClass: "synthetic",
    });
    const gen = transport.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] }, lease);
    await expect((async () => { for await (const _e of gen) { /* drain */ } })())
      .rejects.toMatchObject({ code: "opencode_route_verdict_invalid" });
    expect(launcherFor).not.toHaveBeenCalled();
    expect(decisions).toEqual([expect.objectContaining({ enabled: false, reason: "verdict_invalid" })]);
  });

  // #14228 round 2 (F-01): direct transport construction without a branded
  // sandboxConfig refuses fail-closed; unbranded plain objects refuse too.
  it("#14228 transport without sandboxConfig refuses at construction", () => {
    expect(() => createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => "/tmp/opencode-no-sandbox", tenantKey: "tenant-1",
      launcherFor: () => { throw new Error("must not construct"); }, dataClass: "synthetic",
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
    expect(() => createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => "/tmp/opencode-no-sandbox", tenantKey: "tenant-1",
      launcherFor: () => { throw new Error("must not construct"); }, dataClass: "synthetic",
      sandboxConfig: { filesystem: { denyRead: [] } } as never,
    })).toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
  });

  it("#14220 transport consumes a branded sandboxConfig: sibling tenantKey refuses before spawn, matching passes", async () => {
    const tenantBase = mkdtempSync(join(tmpdir(), "opencode-sandbox-transport-"));
    const sandboxConfig = buildOpencodeSandboxConfig(join(tenantBase, "ws-own"), { tenantBase, tenantKey: "tenant-1" });
    const launcherFor = vi.fn(() => ({ spawnRun: () => fakeProc([]) }) as never);
    const siblingDecisions: { enabled: boolean; reason?: string }[] = [];
    const sibling = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => tenantBase, tenantKey: "tenant-2",
      launcherFor, dataClass: "synthetic", sandboxConfig,
      onRouteDecision: (ev) => siblingDecisions.push({ enabled: ev.enabled, reason: ev.reason }),
    });
    const gen = sibling.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] }, lease);
    await expect((async () => { for await (const _e of gen) { /* drain */ } })())
      .rejects.toMatchObject({ code: "opencode_sandbox_deny_read_incomplete" });
    expect(launcherFor).not.toHaveBeenCalled();
    // #14228 (FIX-1/DI-F2): refusal emits DENY only — never an ALLOW without
    // a matching DENY for a spawn that refused at the deny-read gate.
    expect(siblingDecisions).toEqual([{ enabled: false, reason: "sandbox_deny_read_incomplete" }]);

    const matching = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => tenantBase, tenantKey: "tenant-1",
      launcherFor, dataClass: "synthetic", sandboxConfig,
    });
    for await (const _e of matching.start({ runId: "run-2" } as never, { text: "hi", attachmentIds: [] }, lease)) { /* drain */ }
    expect(launcherFor).toHaveBeenCalledTimes(1);
    rmSync(tenantBase, { recursive: true, force: true });
  });

  // #14228 (F-02/DI-F3): branded configs are frozen at mint — post-brand
  // mutation of denyRead (or the config) fails, and the launcher no longer
  // exports a public brand-mint helper for arbitrary objects.
  it("#14228 branded sandboxConfig is frozen and brand mint is not exported", async () => {
    const tenantBase = mkdtempSync(join(tmpdir(), "opencode-sandbox-freeze-"));
    try {
      const sandboxConfig = buildOpencodeSandboxConfig(join(tenantBase, "ws-own"), { tenantBase, tenantKey: "tenant-1" });
      expect(Object.isFrozen(sandboxConfig)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.filesystem)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.filesystem.denyRead)).toBe(true);
      expect(() => { sandboxConfig.filesystem.denyRead.push("/etc/passwd"); }).toThrow();
      expect(() => { (sandboxConfig.filesystem as { denyRead: string[] }).denyRead = []; }).toThrow();
      // #14228 SEC-F2: remaining branded fields frozen at mint.
      expect(Object.isFrozen(sandboxConfig.filesystem.allowWrite)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.network)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.network.allowedDomains)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.credentials)).toBe(true);
      expect(Object.isFrozen(sandboxConfig.credentials.envVars)).toBe(true);
      expect(sandboxConfig.credentials.envVars.length).toBeGreaterThan(0);
      expect(Object.isFrozen(sandboxConfig.credentials.envVars[0])).toBe(true);
      expect(() => { sandboxConfig.filesystem.allowWrite.push("/etc"); }).toThrow();
      expect(() => { sandboxConfig.network.allowedDomains.push("evil.example"); }).toThrow();
      expect(() => { sandboxConfig.credentials.envVars.push({ name: "X", mode: "deny" }); }).toThrow();
      expect(() => { sandboxConfig.credentials.envVars[0].name = "PWNED"; }).toThrow();
      expect(() => { (sandboxConfig.network as { allowManagedDomainsOnly: boolean }).allowManagedDomainsOnly = false; }).toThrow();
      const launcher = await import("@/server/opencode-launcher") as unknown as Record<string, unknown>;
      expect(launcher.brandOpencodeSandboxConfig).toBeUndefined();
    } finally {
      rmSync(tenantBase, { recursive: true, force: true });
    }
  });

  // #14228 SEC-F1: transport construction rejects smuggled tenantRoots /
  // rootsFor override seams; spawn/erase roots derive from tenantKey only.
  it("SEC-F1 transport rejects smuggled tenantRoots/rootsFor at construction", async () => {
    const tenantBase = mkdtempSync(join(tmpdir(), "opencode-secf1-"));
    try {
      const sandboxConfig = sandboxFor(tenantBase, "tenant-1");
      const fabricated = createOpencodeTenantRoots(tenantBase, "tenant-2");
      expect(() => createOpencodeRunTransportForTest({
        verdict: verdictOf(route), tenantBase: () => tenantBase, tenantKey: "tenant-1",
        launcherFor: () => { throw new Error("must not construct"); }, dataClass: "synthetic",
        sandboxConfig, tenantRoots: fabricated,
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
      expect(() => createOpencodeRunTransportForTest({
        verdict: verdictOf(route), tenantBase: () => tenantBase, tenantKey: "tenant-1",
        launcherFor: () => { throw new Error("must not construct"); }, dataClass: "synthetic",
        sandboxConfig, rootsFor: () => fabricated,
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
      // Fabricated self-consistent pair cannot mint either.
      expect(() => buildOpencodeSandboxConfig(join(tenantBase, "ws-own"), {
        tenantBase, tenantKey: "tenant-1", tenantRoots: fabricated,
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_sandbox_config_invalid" }));
    } finally { rmSync(tenantBase, { recursive: true, force: true }); }
  });

  it("abandoning iteration kills the subprocess (#14179)", async () => {
    const kill = vi.fn();
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const transport = createOpencodeRunTransportForTest({
      verdict: verdictOf(route),
      tenantBase: () => base,
      tenantKey: "tenant-1",
      sandboxConfig: sandboxFor(base, "tenant-1"),
      launcherFor: () => ({
        spawnRun: () => ({
          stdout: (async function* () {
            yield `${JSON.stringify({ type: "text", part: { id: "p1", type: "text", text: "first" } })}\n`;
            await new Promise(() => undefined);
          })(),
          kill,
          onExit: () => () => undefined,
          whenExit: async () => ({ kind: "exit" as const, code: null, signal: "SIGTERM" }),
        }) as never,
      }),
      dataClass: "synthetic",
    });
    for await (const e of transport.start({ runId: "run-1" } as never, { text: "hi", attachmentIds: [] }, lease)) {
      expect(e.payload).toEqual({ type: "text", text: "first" });
      break;
    }
    expect(kill).toHaveBeenCalled();
  });

  it("respondToApproval is typed-unsupported — approvals are never auto-granted", async () => {
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const transport = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => base,
      tenantKey: "tenant-1", sandboxConfig: sandboxFor(base, "tenant-1"),
      launcherFor: () => { throw new Error("must not spawn"); },
      dataClass: "synthetic",
    });
    await expect(transport.respondToApproval(
      { runId: "run-1" } as never, "req-1", "allow", lease,
    )).rejects.toMatchObject({ code: "opencode_approval_unsupported" });
  });

  it("erase kills the live run, awaits exit, then deletes the planted sentinel tree (#14178)", async () => {
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const roots = createOpencodeTenantRoots(base, "tenant-erase");
    const sentinel = join(roots.dataDir, "opencode.db");
    writeFileSync(sentinel, "transcript");
    const kill = vi.fn();
    let resolveExit: (r: { kind: "exit"; code: number | null; signal: string | null }) => void = () => undefined;
    const exitPromise = new Promise<{ kind: "exit"; code: number | null; signal: string | null }>((res) => { resolveExit = res; });
    const transport = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => base,
      tenantKey: "tenant-erase",
      sandboxConfig: sandboxFor(base, "tenant-erase"),
      launcherFor: () => ({
        spawnRun: () => ({
          stdout: (async function* () {
            yield `${JSON.stringify({ type: "text", part: { id: "p1", type: "text", text: "live" } })}\n`;
            await exitPromise;
          })(),
          kill,
          onExit: () => () => undefined,
          whenExit: () => exitPromise,
        }) as never,
      }),
      dataClass: "synthetic",
    });
    const ctx = { runId: "run-erase" } as never;
    for await (const e of transport.start(ctx, { text: "hi", attachmentIds: [] }, lease)) {
      expect(e.payload).toEqual({ type: "text", text: "live" });
      const erasePromise = transport.erase(ctx, { resumeHandle: "ses_1", sessionId: null });
      // Erase must kill first and wait for exit before deleting.
      await vi.waitFor(() => expect(kill).toHaveBeenCalled());
      expect(existsSync(sentinel)).toBe(true);
      resolveExit({ kind: "exit", code: null, signal: "SIGTERM" });
      await expect(erasePromise).resolves.toBe("confirmed");
      break;
    }
    expect(existsSync(sentinel)).toBe(false);
    expect(existsSync(roots.tenantRoot)).toBe(false);
  });

  it("#14182 erase kills+awaits a SIBLING transport's live run on the same root (no resurrection)", async () => {
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const roots = createOpencodeTenantRoots(base, "tenant-sibling");
    const sentinel = join(roots.dataDir, "opencode.db");
    writeFileSync(sentinel, "transcript");
    const siblingKill = vi.fn();
    let resolveSiblingExit: (r: { kind: "exit"; code: number | null; signal: string | null }) => void = () => undefined;
    const siblingExit = new Promise<{ kind: "exit"; code: number | null; signal: string | null }>((res) => { resolveSiblingExit = res; });
    const sibling = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => base, tenantKey: "tenant-sibling",
      sandboxConfig: sandboxFor(base, "tenant-sibling"),
      launcherFor: () => ({
        spawnRun: () => ({
          stdout: (async function* () {
            yield `${JSON.stringify({ type: "text", part: { id: "p1", type: "text", text: "live" } })}\n`;
            await siblingExit;
          })(),
          kill: siblingKill,
          onExit: () => () => undefined,
          whenExit: () => siblingExit,
        }) as never,
      }),
      dataClass: "synthetic",
    });
    const eraser = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => base, tenantKey: "tenant-sibling",
      sandboxConfig: sandboxFor(base, "tenant-sibling"),
      launcherFor: () => { throw new Error("eraser must not spawn"); },
      dataClass: "synthetic",
    });
    const siblingRun = (async () => {
      for await (const _e of sibling.start({ runId: "run-sibling" } as never, { text: "hi", attachmentIds: [] }, lease)) { /* drain */ }
    })();
    await vi.waitFor(() => expect(siblingKill).not.toHaveBeenCalled());
    // Give the sibling spawn a tick to register its live run.
    await new Promise((r) => setTimeout(r, 20));
    const erasePromise = eraser.erase({ runId: "run-other" } as never, { resumeHandle: "ses_1", sessionId: null });
    await vi.waitFor(() => expect(siblingKill).toHaveBeenCalled());
    expect(existsSync(sentinel)).toBe(true); // not deleted until sibling exit is awaited
    resolveSiblingExit({ kind: "exit", code: null, signal: "SIGTERM" });
    await expect(erasePromise).resolves.toBe("confirmed");
    await siblingRun.catch(() => undefined);
    expect(existsSync(sentinel)).toBe(false);
    expect(existsSync(roots.tenantRoot)).toBe(false);
  });

  it("erase refuses traversal tenant keys typed (#14178)", async () => {
    base = mkdtempSync(join(tmpdir(), "opencode-adapter-"));
    const transport = createOpencodeRunTransportForTest({
      verdict: verdictOf(route), tenantBase: () => base,
      tenantKey: "../escape",
      sandboxConfig: sandboxFor(base, "tenant-1"),
      launcherFor: () => ({ spawnRun: () => fakeProc([]) }) as never,
      dataClass: "synthetic",
    });
    await expect(transport.erase(
      { runId: "run-1" } as never, { resumeHandle: "ses_1", sessionId: null },
    )).rejects.toMatchObject({ code: "opencode_tenant_key_invalid" });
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

  it("erase proceeds without a live credential lease (#14178)", async () => {
    const revoked = provider("byok");
    revoked.acquire = vi.fn(async () => { throw Object.assign(new Error("revoked"), { code: "opencode_credentials_revoked" }); });
    const auth = createOpencodeAuthBoundary(revoked);
    const transport = {
      start: vi.fn(async function* () { yield* []; }),
      continue: vi.fn(async function* () { yield* []; }),
      cancel: vi.fn().mockResolvedValue("confirmed" as const),
      reconcile: vi.fn().mockResolvedValue("failed" as const),
      resumeFromCursor: vi.fn(async function* () { yield* []; }),
      respondToApproval: vi.fn().mockResolvedValue(undefined),
      erase: vi.fn().mockResolvedValue("confirmed" as const),
      dispose: vi.fn().mockResolvedValue(undefined),
    };
    const adapter = createOpencodeCodeAdapter(transport, auth);
    await expect(adapter.erase(
      { runId: "run-1" } as never, { resumeHandle: "ses_1", sessionId: null },
    )).resolves.toBe("confirmed");
    expect(revoked.acquire).not.toHaveBeenCalled();
    expect(transport.erase).toHaveBeenCalledOnce();
  });
});

describe("OpenCode production transport and adapter brand (#14225)", () => {
  const route: OpencodeRoute = {
    routeId: "fixture", engineId: "opencode", providerId: "openai",
    modelId: "openai/gpt-synthetic#default", billingModel: "byok",
    registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
    credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
    proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  };
  const lease = { accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" };
  const verdictOf = (r: OpencodeRoute) => {
    const res = resolveOpencodeRouteForTest([r], {
      providerId: r.providerId, modelId: r.modelId, billingModel: r.billingModel,
      euTenant: false, capWithinLimit: true,
    });
    if (!res.ok) throw new Error("fixture denied");
    return res;
  };

  it("production transport refuses a smuggled launcherFor option typed", () => {
    const base = mkdtempSync(join(tmpdir(), "opencode-prod-transport-"));
    try {
      const sandboxConfig = buildOpencodeSandboxConfig(join(base, "ws"), { tenantBase: base, tenantKey: "tenant-1" });
      expect(() => createOpencodeRunTransport({
        verdict: verdictOf(route), tenantBase: () => base, tenantKey: "tenant-1",
        dataClass: "synthetic", sandboxConfig, cwd: base,
        launcherFor: () => { throw new Error("must not construct"); },
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally { rmSync(base, { recursive: true, force: true }); }
  });

  it("production transport requires cwd and re-checks the verdict at spawn", async () => {
    const base = mkdtempSync(join(tmpdir(), "opencode-prod-transport-"));
    try {
      const sandboxConfig = buildOpencodeSandboxConfig(join(base, "ws"), { tenantBase: base, tenantKey: "tenant-1" });
      expect(() => createOpencodeRunTransport({
        verdict: verdictOf(route), tenantBase: () => base, tenantKey: "tenant-1",
        dataClass: "synthetic", sandboxConfig,
      } as never)).toThrowError(expect.objectContaining({ code: "opencode_tenant_base_unconfigured" }));
      const transport = createOpencodeRunTransport({
        verdict: { ok: true, route } as never, tenantBase: () => base, tenantKey: "tenant-1",
        dataClass: "synthetic", sandboxConfig, cwd: base,
      });
      const gen = transport.start({ runId: "run-forged" } as never, { text: "hi", attachmentIds: [] }, lease);
      await expect((async () => { for await (const _e of gen) { /* drain */ } })())
        .rejects.toMatchObject({ code: "opencode_route_verdict_invalid" });
    } finally { rmSync(base, { recursive: true, force: true }); }
  });

  it("ForTest transport helper refuses outside a test environment", () => {
    const env = process.env as Record<string, string | undefined>;
    const savedVitest = env.VITEST;
    const savedNodeEnv = env.NODE_ENV;
    delete env.VITEST;
    env.NODE_ENV = "production";
    try {
      expect(() => createOpencodeRunTransportForTest({} as never))
        .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    } finally {
      if (savedVitest === undefined) delete env.VITEST; else env.VITEST = savedVitest;
      if (savedNodeEnv === undefined) delete env.NODE_ENV; else env.NODE_ENV = savedNodeEnv;
    }
  });

  it("adapter brand: minted adapters pass, plain look-alikes fail", () => {
    const auth = createOpencodeAuthBoundary(provider("byok"));
    const transport = {
      start: vi.fn(async function* () { yield* []; }),
      continue: vi.fn(async function* () { yield* []; }),
      cancel: vi.fn().mockResolvedValue("confirmed" as const),
      reconcile: vi.fn().mockResolvedValue("failed" as const),
      resumeFromCursor: vi.fn(async function* () { yield* []; }),
      respondToApproval: vi.fn().mockResolvedValue(undefined),
      erase: vi.fn().mockResolvedValue("confirmed" as const),
      dispose: vi.fn().mockResolvedValue(undefined),
    };
    expect(isOpencodeCodeAdapter(createOpencodeCodeAdapter(transport, auth))).toBe(true);
    expect(isOpencodeCodeAdapter({ ...createOpencodeCodeAdapter(transport, auth) })).toBe(false);
    expect(isOpencodeCodeAdapter({})).toBe(false);
    expect(isOpencodeCodeAdapter(undefined)).toBe(false);
  });
});
