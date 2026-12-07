import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import {
  mkdtempSync,
  mkdirSync,
  rmSync,
  readdirSync,
  chmodSync,
  symlinkSync,
  lstatSync,
  writeFileSync,
} from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { IncomingMessage, ServerResponse } from "http";

// Real filesystem, real temp dirs — the write+unlink probe and the
// populated-count are the whole point of this module, so mocking `fs` would
// make the tests vacuous (a bind-mount over overlay is exactly why the classic
// st_dev check is inert; only a REAL write proves "this host can serve"). Only
// observability and logger are mocked, so the boot-mirror and warn probe can
// assert call counts and structured payloads.
const mockReportSilentFallback = vi.fn();
vi.mock("../../server/observability", () => ({
  reportSilentFallback: (...args: unknown[]) => mockReportSilentFallback(...args),
}));

const mockLoggerWarn = vi.fn();
const mockCreateChildLogger = vi.fn((_name?: string) => ({
  warn: (...args: unknown[]) => mockLoggerWarn(...args),
  info: vi.fn(),
  error: vi.fn(),
  debug: vi.fn(),
}));
vi.mock("../../server/logger", () => ({
  default: mockCreateChildLogger(),
  createChildLogger: (name: string) => mockCreateChildLogger(name),
}));

const ORIGINAL_ENV = process.env;
let tmpRoot: string;

beforeEach(() => {
  process.env = { ...ORIGINAL_ENV };
  mockReportSilentFallback.mockReset();
  mockLoggerWarn.mockReset();
  mockCreateChildLogger.mockClear();
  tmpRoot = mkdtempSync(join(tmpdir(), "readyz-test-"));
  // Isolate HOME and WORKTREE_ROOT so no test ever writes .readyz-probe-* to
  // the real user's ~/.claude or host worktree directory.
  process.env.HOME = join(tmpRoot, "isolated-home");
  process.env.WORKTREE_ROOT = join(tmpRoot, "isolated-worktrees");
});

afterEach(() => {
  vi.unstubAllEnvs();
  process.env = ORIGINAL_ENV;
  try {
    rmSync(tmpRoot, { recursive: true, force: true });
  } catch {
    /* best-effort */
  }
});

function populate(root: string, n: number): void {
  for (let i = 0; i < n; i++) {
    mkdirSync(join(root, `ws-uuid-${i}`));
  }
}

function mockReqRes(
  remoteAddress: string | undefined,
  host: string | undefined,
  extraHeaders: Record<string, string> = {},
) {
  const req = {
    socket: { remoteAddress },
    headers: { host, ...extraHeaders },
  } as unknown as IncomingMessage;
  const writeHead = vi.fn();
  const end = vi.fn();
  const res = { writeHead, end } as unknown as ServerResponse;
  return { req, res, writeHead, end };
}

describe("buildReadinessResponse", () => {
  it("writable + populated (count 5) → ready:true, both checks true", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 5);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(true);
    expect(r.checks.workspaces_writable).toBe(true);
    expect(r.checks.workspaces_populated).toBe(true);
  });

  it("bare-host simulation: writable but empty → ready:false, workspaces_populated:false", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot; // exists + writable, zero workspace dirs
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.workspaces_writable).toBe(true);
    expect(r.checks.workspaces_populated).toBe(false);
  });

  it("read-only / unmounted: write-probe throws (ENOENT root) → ready:false, workspaces_writable:false", async () => {
    process.env.WORKSPACES_ROOT = join(tmpRoot, "does-not-exist"); // absent → writeFileSync ENOENT
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.workspaces_writable).toBe(false);
  });

  it("read-only mount (present dir, chmod 0555 → EACCES on write) → ready:false, workspaces_writable:false", async () => {
    // The module's raison d'être: a PRESENT but non-writable mount (the
    // silent-write-loss mode) — distinct from ENOENT (absent). root bypasses
    // Unix perm bits, so skip under root (CI containers sometimes run as root).
    if (process.getuid?.() === 0) return;
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 2); // populated, so ONLY the writable check can fail
    chmodSync(tmpRoot, 0o555); // read+execute, no write → writeFileSync EACCES
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    chmodSync(tmpRoot, 0o755); // restore so afterEach rmSync can clean up
    expect(r.ready).toBe(false);
    expect(r.checks.workspaces_writable).toBe(false);
    expect(r.checks.workspaces_populated).toBe(true); // proves ONLY writable failed
  });

  it("fail-closed: never throws even for a pathological root", async () => {
    process.env.WORKSPACES_ROOT = "\0invalid"; // NUL byte → fs throws internally
    const { buildReadinessResponse } = await import("../../server/readiness");
    expect(() => buildReadinessResponse()).not.toThrow();
    expect(buildReadinessResponse().ready).toBe(false);
  });

  it("WORKSPACES_ROOT resolved once and honored by BOTH signals (no split-brain, real count)", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 3);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    // populated is derived from the REAL countWorkspaceDirsAt(root) — if the
    // count read a different (cached) root it would be 0 here.
    expect(r.checks.workspaces_populated).toBe(true);
    expect(r.checks.workspaces_writable).toBe(true);
    // the write probe cleaned up after itself — no lingering .readyz-probe file.
    expect(readdirSync(tmpRoot).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
  });

  it("lost+found at root with zero UUID dirs → workspaces_populated:false", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    mkdirSync(join(tmpRoot, "lost+found"));
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.checks.workspaces_populated).toBe(false);
  });
});

describe("handleReadyzRequest", () => {
  it("loopback peer + ready host → 200 with readiness body", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 2);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(200, expect.any(Object));
    expect(end).toHaveBeenCalledWith(expect.stringContaining('"ready":true'));
  });

  it("loopback peer + not-ready host (empty) → 503 with full checks body", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot; // writable but empty
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("::1", "localhost:3000");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    // parse the body (not substring) and pin the 503 contract symmetrically
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.workspaces_populated).toBe(false);
    expect(body.checks.workspaces_writable).toBe(true);
  });

  it("IPv4-mapped-IPv6 loopback peer (::ffff:127.0.0.1) + ready host → 200", async () => {
    // exercises the isLoopbackPeer mapped-form branch; a regression removing it
    // would 403 this same-host caller and ship green without this case.
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 2);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead } = mockReqRes("::ffff:127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(200, expect.any(Object));
  });

  it("non-loopback peer → 403, no readiness body", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 5);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("203.0.113.5", "127.0.0.1");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(403, expect.any(Object));
    expect(end).toHaveBeenCalledWith(expect.stringContaining("forbidden"));
    // body must NOT leak topology signals
    expect(end).not.toHaveBeenCalledWith(expect.stringContaining("workspaces_"));
  });

  // A tenant who knows the origin IP can put it behind their OWN Cloudflare zone and rewrite Host
  // to 127.0.0.1; Cloudflare still adds cf-ray / cf-connecting-ip, which a loopback caller never sends.
  it.each(["cf-ray", "cf-connecting-ip", "forwarded", "x-real-ip", "x-forwarded-for"])(
    "loopback peer + loopback Host + proxy marker %s → 403",
    async (marker) => {
      process.env.WORKSPACES_ROOT = tmpRoot;
      populate(tmpRoot, 5);
      const { handleReadyzRequest } = await import("../../server/readiness");
      const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1", { [marker]: "x" });
      handleReadyzRequest(req, res);
      expect(writeHead).toHaveBeenCalledWith(403, expect.any(Object));
      expect(end).not.toHaveBeenCalledWith(expect.stringContaining("workspaces_"));
    },
  );

  it("loopback peer but non-loopback Host header → 403 (secondary gate)", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 5);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead } = mockReqRes("127.0.0.1", "app.example.com");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(403, expect.any(Object));
  });

  // Container-networking regression lock (readyz peer-gate 403 fix). A host-side
  // `curl 127.0.0.1:3000` reaches the bridge-networked prod container with the
  // docker bridge gateway (172.17.0.1) as the socket peer — NOT loopback — so it
  // MUST 403. The fix is to run the probe INSIDE the container (docker exec), where
  // the peer is a genuine 127.0.0.1; it does NOT widen isLoopbackPeer to the
  // gateway. These cases fail if a future editor "simplifies" by accepting the
  // bridge gateway, which under docker userland-proxy is indistinguishable from
  // off-host traffic and would collapse the boundary to the attacker-set Host header.
  it("docker bridge gateway peer (172.17.0.1) + loopback Host → 403 (do NOT widen the peer gate)", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 5);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("172.17.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(403, expect.any(Object));
    expect(end).not.toHaveBeenCalledWith(expect.stringContaining("workspaces_"));
  });

  it("IPv4-mapped bridge gateway peer (::ffff:172.17.0.1) + loopback Host → 403", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 5);
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead } = mockReqRes("::ffff:172.17.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);
    expect(writeHead).toHaveBeenCalledWith(403, expect.any(Object));
  });

  it("route try/catch → 503 with all 6 checks false (never propagates a throw to the crash handlers)", async () => {
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1");
    // Inject a builder that throws — proves the handler's try/catch converts it
    // to a 503 rather than an unhandled rejection (→ process.exit(1) restart).
    handleReadyzRequest(req, res, () => {
      throw new Error("boom");
    });
    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks).toEqual({
      workspaces_writable: false,
      workspaces_populated: false,
      worktrees_on_luks: false,
      worktrees_writable: false,
      transcripts_on_luks: false,
      transcripts_writable: false,
    });
  });
});

describe("LUKS readiness enforcement for worktrees and transcripts (#13365 PR-3b)", () => {
  function setupHealthyLuksLayout(base: string, populatedCount = 1) {
    const wsDir = join(base, "workspaces");
    const wtDir = join(base, "worktrees");
    const homeDir = join(base, "home");
    const claudeDir = join(homeDir, ".claude");
    const claudeProjectsDir = join(claudeDir, "projects");
    mkdirSync(wsDir, { recursive: true });
    mkdirSync(wtDir, { recursive: true });
    mkdirSync(claudeProjectsDir, { recursive: true });
    populate(wsDir, populatedCount);
    process.env.WORKSPACES_ROOT = wsDir;
    process.env.WORKTREE_ROOT = wtDir;
    process.env.HOME = homeDir;
    return { wsDir, wtDir, homeDir, claudeDir, claudeProjectsDir };
  }

  beforeEach(async () => {
    vi.resetModules();
  });

  it("NODE_ENV=production + all 4 LUKS paths on same dev & writable → ready:true, all 6 checks true, zero drift emits", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { wtDir, claudeDir, claudeProjectsDir } = setupHealthyLuksLayout(tmpRoot, 2);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(true);
    expect(r.checks).toEqual({
      workspaces_writable: true,
      workspaces_populated: true,
      worktrees_on_luks: true,
      worktrees_writable: true,
      transcripts_on_luks: true,
      transcripts_writable: true,
    });
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    // Write probes cleaned up on all probed dirs
    expect(readdirSync(wtDir).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
    expect(readdirSync(claudeDir).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
    expect(readdirSync(claudeProjectsDir).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
  });

  it("R-PR3-PROD-ENFORCE: NODE_ENV=production + GIT_DATA_STORE_ENABLED=false still enforces all 4 LUKS booleans", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.GIT_DATA_STORE_ENABLED = "false";
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    rmSync(wtDir, { recursive: true, force: true });
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.workspaces_writable).toBe(true);
    expect(r.checks.workspaces_populated).toBe(true);
    expect(r.checks.worktrees_on_luks).toBe(false);
    expect(r.checks.worktrees_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + worktrees absent → ready:false, emits workspaces-luks-drift with verified SOLEUR_HOST_KEY", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_KEY = "web-1";
    process.env.SOLEUR_HOST_ROSTER = JSON.stringify({ "web-1": "10.0.1.5" });
    process.env.SOLEUR_HOST_PRIVATE_IP = "10.0.1.5";
    delete process.env.SOLEUR_HOST_ID;
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    rmSync(wtDir, { recursive: true, force: true });
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.worktrees_on_luks).toBe(false);
    expect(r.checks.worktrees_writable).toBe(false);
    expect(r.checks.transcripts_on_luks).toBe(true);
    expect(r.checks.transcripts_writable).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "web-1", reason: "worktrees_luks_not_on_luks" },
        extra: expect.objectContaining({
          enforced: true,
          host: "web-1",
          reason: "worktrees_luks_not_on_luks",
          checks: r.checks,
        }),
      }),
    );
  });

  it("safeHostTag (#12910): unverified or malformed SOLEUR_HOST_KEY never leaks raw env text; falls back strictly to 'unknown'", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_KEY = "spoofed-unverified\nkey=injected";
    delete process.env.SOLEUR_HOST_ROSTER;
    delete process.env.SOLEUR_HOST_PRIVATE_IP;
    delete process.env.SOLEUR_HOST_ID;
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    rmSync(wtDir, { recursive: true, force: true });
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "unknown", reason: "worktrees_luks_not_on_luks" },
        extra: expect.objectContaining({ host: "unknown" }),
      }),
    );
  });

  it("NODE_ENV=production + worktrees is a symlink → worktrees_on_luks:false, worktrees_writable:false, emits drift", async () => {
    vi.stubEnv("NODE_ENV", "production");
    delete process.env.SOLEUR_HOST_KEY;
    delete process.env.SOLEUR_HOST_ID;
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    const realTarget = join(tmpRoot, "real-wt-target");
    mkdirSync(realTarget);
    rmSync(wtDir, { recursive: true, force: true });
    symlinkSync(realTarget, wtDir);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.worktrees_on_luks).toBe(false);
    expect(r.checks.worktrees_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        // safeHostTag falls back cleanly to "unknown" when resolveHostId() throws in prod
        tags: { host: "unknown", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + worktrees unwritable (chmod 0555) → ready:false, emits worktrees_luks_not_writable", async () => {
    if (process.getuid?.() === 0) return;
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-2";
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    chmodSync(wtDir, 0o555);
    try {
      const { buildReadinessResponse } = await import("../../server/readiness");
      const r = buildReadinessResponse();
      expect(r.ready).toBe(false);
      expect(r.checks.worktrees_on_luks).toBe(true);
      expect(r.checks.worktrees_writable).toBe(false);
      expect(r.checks.transcripts_on_luks).toBe(true);
      expect(r.checks.transcripts_writable).toBe(true);
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "workspaces-luks",
          op: "workspaces-luks-drift",
          tags: { host: "hetzner-2", reason: "worktrees_luks_not_writable" },
        }),
      );
    } finally {
      chmodSync(wtDir, 0o755);
    }
  });

  it("NODE_ENV=production + $HOME/.claude missing → transcripts_on_luks/writable false, ready:false, emits drift", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeDir } = setupHealthyLuksLayout(tmpRoot, 1);
    rmSync(claudeDir, { recursive: true, force: true });
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.worktrees_on_luks).toBe(true);
    expect(r.checks.worktrees_writable).toBe(true);
    expect(r.checks.transcripts_on_luks).toBe(false);
    expect(r.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + $HOME/.claude/projects missing → transcripts_on_luks/writable false, ready:false, emits drift", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeProjectsDir } = setupHealthyLuksLayout(tmpRoot, 1);
    rmSync(claudeProjectsDir, { recursive: true, force: true });
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.transcripts_on_luks).toBe(false);
    expect(r.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + $HOME/.claude/projects is symlink → transcripts_on_luks/writable false, ready:false", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeProjectsDir } = setupHealthyLuksLayout(tmpRoot, 1);
    const target = join(tmpRoot, "real-projects");
    mkdirSync(target);
    rmSync(claudeProjectsDir, { recursive: true, force: true });
    symlinkSync(target, claudeProjectsDir);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.transcripts_on_luks).toBe(false);
    expect(r.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + $HOME/.claude is symlink → transcripts_on_luks/writable false, ready:false, emits drift", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeDir } = setupHealthyLuksLayout(tmpRoot, 1);
    const target = join(tmpRoot, "real-claude");
    mkdirSync(join(target, "projects"), { recursive: true });
    rmSync(claudeDir, { recursive: true, force: true });
    symlinkSync(target, claudeDir);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.transcripts_on_luks).toBe(false);
    expect(r.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it("NODE_ENV=production + $HOME/.claude unwritable (chmod 0555) → ready:false, emits worktrees_luks_not_writable", async () => {
    if (process.getuid?.() === 0) return;
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeDir } = setupHealthyLuksLayout(tmpRoot, 1);
    chmodSync(claudeDir, 0o555);
    try {
      const { buildReadinessResponse } = await import("../../server/readiness");
      const r = buildReadinessResponse();
      expect(r.ready).toBe(false);
      expect(r.checks.transcripts_on_luks).toBe(true);
      expect(r.checks.transcripts_writable).toBe(false);
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "workspaces-luks",
          op: "workspaces-luks-drift",
          tags: { host: "hetzner-1", reason: "worktrees_luks_not_writable" },
        }),
      );
    } finally {
      chmodSync(claudeDir, 0o755);
    }
  });

  it("NODE_ENV=production + $HOME/.claude/projects unwritable (chmod 0555) → ready:false, emits worktrees_luks_not_writable", async () => {
    if (process.getuid?.() === 0) return;
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { claudeProjectsDir } = setupHealthyLuksLayout(tmpRoot, 1);
    chmodSync(claudeProjectsDir, 0o555);
    try {
      const { buildReadinessResponse } = await import("../../server/readiness");
      const r = buildReadinessResponse();
      expect(r.ready).toBe(false);
      expect(r.checks.transcripts_on_luks).toBe(true);
      expect(r.checks.transcripts_writable).toBe(false);
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "workspaces-luks",
          op: "workspaces-luks-drift",
          tags: { host: "hetzner-1", reason: "worktrees_luks_not_writable" },
        }),
      );
    } finally {
      chmodSync(claudeProjectsDir, 0o755);
    }
  });

  it("NODE_ENV=production + web-2 shape (workspaces_populated:false, all 4 LUKS booleans true) → ready:false, ZERO drift emits", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-web2";
    setupHealthyLuksLayout(tmpRoot, 0); // zero workspaces populated
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks).toEqual({
      workspaces_writable: true,
      workspaces_populated: false,
      worktrees_on_luks: true,
      worktrees_writable: true,
      transcripts_on_luks: true,
      transcripts_writable: true,
    });
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("cooldown rate-limits workspaces-luks-drift: suppresses 2nd emit within 15 min, re-emits after 15m+1ms", async () => {
    vi.useFakeTimers();
    try {
      vi.setSystemTime(new Date("2026-12-07T21:00:00.000Z"));
      vi.stubEnv("NODE_ENV", "production");
      process.env.SOLEUR_HOST_ID = "hetzner-1";
      const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
      rmSync(wtDir, { recursive: true, force: true });
      const { buildReadinessResponse } = await import("../../server/readiness");

      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);

      // 14m 59s later — still inside 15-min cooldown
      vi.advanceTimersByTime(15 * 60 * 1000 - 1_000);
      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);

      // Past 15m + 1ms from first emit → emits again
      vi.advanceTimersByTime(1_001);
      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });

  it("buildReadinessResponse outer catch returns all 6 booleans false", async () => {
    const { buildReadinessResponse } = await import("../../server/readiness");
    Object.defineProperty(process.env, "WORKSPACES_ROOT", {
      configurable: true,
      get() {
        throw new Error("env exploded");
      },
    });
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks).toEqual({
      workspaces_writable: false,
      workspaces_populated: false,
      worktrees_on_luks: false,
      worktrees_writable: false,
      transcripts_on_luks: false,
      transcripts_writable: false,
    });
  });

  it("non-production (NODE_ENV=test) with absent worktree/claude dirs stays ready:true, reports 4 LUKS booleans false, emits ZERO drift", async () => {
    vi.stubEnv("NODE_ENV", "test");
    process.env.WORKSPACES_ROOT = tmpRoot;
    process.env.WORKTREE_ROOT = join(tmpRoot, "missing-wt");
    process.env.HOME = join(tmpRoot, "missing-home");
    populate(tmpRoot, 1);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(true);
    expect(r.checks).toEqual({
      workspaces_writable: true,
      workspaces_populated: true,
      worktrees_on_luks: false,
      worktrees_writable: false,
      transcripts_on_luks: false,
      transcripts_writable: false,
    });
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("isDirOnSameDevice returns false on st_dev mismatch, regular file, and trailing-slash symlink, and true on exact device match", async () => {
    const dir = join(tmpRoot, "dev-check");
    mkdirSync(dir);
    const file = join(tmpRoot, "regular-file");
    writeFileSync(file, "not-a-dir");
    const sym = join(tmpRoot, "sym-dir");
    symlinkSync(dir, sym);
    const dev = lstatSync(dir).dev;
    const { isDirOnSameDevice } = await import("../../server/readiness");
    expect(isDirOnSameDevice(dir, dev)).toBe(true);
    expect(isDirOnSameDevice(`${dir}/`, dev)).toBe(true);
    expect(isDirOnSameDevice(dir, dev + 1)).toBe(false);
    expect(isDirOnSameDevice(file, dev)).toBe(false);
    expect(isDirOnSameDevice(sym, dev)).toBe(false);
    expect(isDirOnSameDevice(`${sym}/`, dev)).toBe(false);
    expect(isDirOnSameDevice("", lstatSync("/").dev)).toBe(false);
  });

  it("trailing-slash symlink WORKTREE_ROOT is rejected fail-closed (not dereferenced by lstatSync)", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
    const realTarget = join(tmpRoot, "real-wt-slash");
    mkdirSync(realTarget);
    rmSync(wtDir, { recursive: true, force: true });
    symlinkSync(realTarget, wtDir);
    process.env.WORKTREE_ROOT = `${wtDir}/`;
    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(false);
    expect(r.checks.worktrees_on_luks).toBe(false);
    expect(r.checks.worktrees_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });

  it.each([
    { label: "WORKTREE_ROOT", mismatchKey: "wtDir" as const, expectedField: "worktrees_on_luks" as const },
    { label: "$HOME/.claude", mismatchKey: "claudeDir" as const, expectedField: "transcripts_on_luks" as const },
    { label: "$HOME/.claude/projects", mismatchKey: "claudeProjectsDir" as const, expectedField: "transcripts_on_luks" as const },
  ])(
    "end-to-end st_dev mismatch on writable $label → $expectedField:false while writable:true, ready:false, emits worktrees_luks_not_on_luks (single 4-call pass)",
    async ({ mismatchKey, expectedField }) => {
      vi.stubEnv("NODE_ENV", "production");
      process.env.SOLEUR_HOST_ID = "hetzner-1";
      const layout = setupHealthyLuksLayout(tmpRoot, 1);
      const wsDev = lstatSync(layout.wsDir).dev;
      const mismatchedPath = layout[mismatchKey];
      const getDev = vi.fn((target: string) =>
        target === mismatchedPath ? wsDev + 1 : lstatSync(target).dev,
      );
      const { buildReadinessResponse } = await import("../../server/readiness");
      const r = buildReadinessResponse({ getDev });
      expect(getDev).toHaveBeenCalledTimes(4);
      expect(r.ready).toBe(false);
      expect(r.checks.workspaces_writable).toBe(true);
      expect(r.checks.workspaces_populated).toBe(true);
      expect(r.checks.worktrees_writable).toBe(true);
      expect(r.checks.transcripts_writable).toBe(true);
      expect(r.checks[expectedField]).toBe(false);
      if (expectedField === "worktrees_on_luks") {
        expect(r.checks.transcripts_on_luks).toBe(true);
      } else {
        expect(r.checks.worktrees_on_luks).toBe(true);
      }
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "workspaces-luks",
          op: "workspaces-luks-drift",
          tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
        }),
      );
    },
  );

  it("WORKSPACES_ROOT as symlink or absent while WORKTREE_ROOT and $HOME/.claude/projects are valid real dirs → workspaces_writable/worktrees_on_luks/transcripts_on_luks all false, ready:false", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const { wsDir } = setupHealthyLuksLayout(tmpRoot, 1);

    // Case 1: WORKSPACES_ROOT is a symlink to a real populated dir
    const realWsTarget = join(tmpRoot, "real-ws-target");
    mkdirSync(realWsTarget);
    populate(realWsTarget, 2);
    rmSync(wsDir, { recursive: true, force: true });
    symlinkSync(realWsTarget, wsDir);
    const { buildReadinessResponse } = await import("../../server/readiness");
    const rSym = buildReadinessResponse();
    expect(rSym.ready).toBe(false);
    expect(rSym.checks.workspaces_writable).toBe(false);
    expect(rSym.checks.worktrees_on_luks).toBe(false);
    expect(rSym.checks.transcripts_on_luks).toBe(false);
    expect(rSym.checks.worktrees_writable).toBe(true);
    expect(rSym.checks.transcripts_writable).toBe(true);

    // Case 2: WORKSPACES_ROOT is absent
    rmSync(wsDir, { force: true });
    const rAbsent = buildReadinessResponse();
    expect(rAbsent.ready).toBe(false);
    expect(rAbsent.checks.workspaces_writable).toBe(false);
    expect(rAbsent.checks.worktrees_on_luks).toBe(false);
    expect(rAbsent.checks.transcripts_on_luks).toBe(false);
    expect(rAbsent.checks.worktrees_writable).toBe(true);
    expect(rAbsent.checks.transcripts_writable).toBe(true);
  });

  it("per-reason cooldown: worktrees_luks_not_writable does NOT suppress worktrees_luks_not_on_luks; backward clock step does NOT suppress re-emit", async () => {
    if (process.getuid?.() === 0) return;
    vi.useFakeTimers();
    try {
      vi.setSystemTime(new Date("2026-12-07T21:00:00.000Z"));
      vi.stubEnv("NODE_ENV", "production");
      process.env.SOLEUR_HOST_ID = "hetzner-1";
      const { wtDir } = setupHealthyLuksLayout(tmpRoot, 1);
      const { buildReadinessResponse } = await import("../../server/readiness");

      // 1) First failure: unwritable (worktrees_luks_not_writable)
      chmodSync(wtDir, 0o555);
      try {
        buildReadinessResponse();
      } finally {
        chmodSync(wtDir, 0o755);
      }
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
      expect(mockReportSilentFallback).toHaveBeenLastCalledWith(
        null,
        expect.objectContaining({
          tags: { host: "hetzner-1", reason: "worktrees_luks_not_writable" },
        }),
      );

      // 2) 1 minute later, escalate to not_on_luks — distinct reason MUST NOT be suppressed
      vi.advanceTimersByTime(60_000);
      rmSync(wtDir, { recursive: true, force: true });
      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(2);
      expect(mockReportSilentFallback).toHaveBeenLastCalledWith(
        null,
        expect.objectContaining({
          tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
        }),
      );

      // 3) Same reason 1 min forward is suppressed
      vi.advanceTimersByTime(60_000);
      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(2);

      // 4) Backward NTP clock jump MUST NOT suppress re-emit
      vi.setSystemTime(new Date("2026-12-07T20:55:00.000Z"));
      buildReadinessResponse();
      expect(mockReportSilentFallback).toHaveBeenCalledTimes(3);
    } finally {
      vi.useRealTimers();
    }
  });

  it("handleReadyzRequest under NODE_ENV=production: LUKS failure → 503 with 6-boolean checks; benign web-2 → 503 with ZERO drift emits", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-web2";
    const { wtDir } = setupHealthyLuksLayout(tmpRoot, 0); // benign web-2: unpopulated, all 4 LUKS true
    const { handleReadyzRequest } = await import("../../server/readiness");

    // Benign web-2 shape → HTTP 503, all 4 LUKS true, ZERO drift emits
    const benign = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(benign.req, benign.res);
    expect(benign.writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const benignBody = JSON.parse(benign.end.mock.calls[0][0] as string);
    expect(benignBody.ready).toBe(false);
    expect(benignBody.checks).toEqual({
      workspaces_writable: true,
      workspaces_populated: false,
      worktrees_on_luks: true,
      worktrees_writable: true,
      transcripts_on_luks: true,
      transcripts_writable: true,
    });
    expect(mockReportSilentFallback).not.toHaveBeenCalled();

    // Now break WORKTREE_ROOT → HTTP 503, worktrees_on_luks/writable false, drift emitted
    rmSync(wtDir, { recursive: true, force: true });
    const broken = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(broken.req, broken.res);
    expect(broken.writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const brokenBody = JSON.parse(broken.end.mock.calls[0][0] as string);
    expect(brokenBody.ready).toBe(false);
    expect(brokenBody.checks).toEqual({
      workspaces_writable: true,
      workspaces_populated: false,
      worktrees_on_luks: false,
      worktrees_writable: false,
      transcripts_on_luks: true,
      transcripts_writable: true,
    });
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-web2", reason: "worktrees_luks_not_on_luks" },
      }),
    );
  });
});

describe("verifyWorkspacesMountOnce", () => {
  it("mirrors ONE reportSilentFallback on a not-ready boot and logs worktrees_luks_probe with enforced=0 in test", async () => {
    vi.stubEnv("NODE_ENV", "test");
    process.env.WORKSPACES_ROOT = join(tmpRoot, "absent"); // not ready
    process.env.WORKTREE_ROOT = join(tmpRoot, "absent-wt");
    process.env.HOME = join(tmpRoot, "absent-home");
    vi.resetModules();
    const { verifyWorkspacesMountOnce } = await import("../../server/readiness");
    verifyWorkspacesMountOnce();
    verifyWorkspacesMountOnce(); // latched — must not fire twice
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "workspaces-mount", op: "boot-readiness" }),
    );
    expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
    expect(mockLoggerWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "worktrees_luks_probe",
        enforced: 0,
        worktrees_on_luks: false,
        worktrees_writable: false,
        transcripts_on_luks: false,
        transcripts_writable: false,
      }),
      expect.stringContaining("worktrees_luks_probe enforced=0 "),
    );
  });

  it("does NOT report on a ready boot and logs worktrees_luks_probe with enforced=1 in production", async () => {
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const wsDir = join(tmpRoot, "ws");
    const wtDir = join(tmpRoot, "wt");
    const homeDir = join(tmpRoot, "home");
    mkdirSync(wsDir);
    mkdirSync(wtDir);
    mkdirSync(join(homeDir, ".claude", "projects"), { recursive: true });
    populate(wsDir, 1);
    process.env.WORKSPACES_ROOT = wsDir;
    process.env.WORKTREE_ROOT = wtDir;
    process.env.HOME = homeDir;
    vi.resetModules();
    const { verifyWorkspacesMountOnce } = await import("../../server/readiness");
    expect(mockCreateChildLogger).toHaveBeenCalledWith("readiness");
    verifyWorkspacesMountOnce();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
    expect(mockLoggerWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "worktrees_luks_probe",
        enforced: 1,
        host: "hetzner-1",
        worktrees_on_luks: true,
        worktrees_writable: true,
        transcripts_on_luks: true,
        transcripts_writable: true,
        workspaces_writable: true,
        workspaces_populated: true,
      }),
      expect.stringContaining(
        "worktrees_luks_probe enforced=1 host=hetzner-1 worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true workspaces_writable=true workspaces_populated=true",
      ),
    );
  });

  it("under NODE_ENV=production LUKS failure: logs closed-grammar worktrees_luks_probe enforced=1 and emits BOTH workspaces-luks-drift and boot-readiness", async () => {
    const WORKTREES_PROBE_GRAMMAR =
      /^worktrees_luks_probe enforced=[01] host=[a-zA-Z0-9._-]+ worktrees_on_luks=(true|false) worktrees_writable=(true|false) transcripts_on_luks=(true|false) transcripts_writable=(true|false) workspaces_writable=(true|false) workspaces_populated=(true|false)$/;
    vi.stubEnv("NODE_ENV", "production");
    process.env.SOLEUR_HOST_ID = "hetzner-1";
    const wsDir = join(tmpRoot, "ws-fail");
    const homeDir = join(tmpRoot, "home-fail");
    mkdirSync(wsDir);
    mkdirSync(join(homeDir, ".claude", "projects"), { recursive: true });
    populate(wsDir, 1);
    process.env.WORKSPACES_ROOT = wsDir;
    process.env.WORKTREE_ROOT = join(tmpRoot, "missing-wt");
    process.env.HOME = homeDir;
    vi.resetModules();
    const { verifyWorkspacesMountOnce } = await import("../../server/readiness");
    verifyWorkspacesMountOnce();

    expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
    const warnMsg = String(mockLoggerWarn.mock.calls[0][1]);
    expect(warnMsg).toMatch(WORKTREES_PROBE_GRAMMAR);
    expect(warnMsg).toContain("enforced=1 host=hetzner-1 worktrees_on_luks=false worktrees_writable=false");

    expect(mockReportSilentFallback).toHaveBeenCalledTimes(2);
    expect(mockReportSilentFallback).toHaveBeenNthCalledWith(
      1,
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: { host: "hetzner-1", reason: "worktrees_luks_not_on_luks" },
      }),
    );
    expect(mockReportSilentFallback).toHaveBeenNthCalledWith(
      2,
      null,
      expect.objectContaining({
        feature: "workspaces-mount",
        op: "boot-readiness",
      }),
    );
  });
});
