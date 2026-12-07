import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import {
  mkdtempSync,
  mkdirSync,
  rmSync,
  readdirSync,
  chmodSync,
  symlinkSync,
  statSync,
} from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { IncomingMessage, ServerResponse } from "http";

// Real filesystem, real temp dirs — the write+unlink probe and the
// populated-count are the whole point of this module, so mocking `fs` would
// make the tests vacuous (a bind-mount over overlay is exactly why the classic
// st_dev check is inert; only a REAL write proves "this host can serve"). Only
// observability and logger are mocked, so the boot-mirror and LUKS drift alerts
// can assert call counts and exact log lines.
const mockReportSilentFallback = vi.fn();
vi.mock("../../server/observability", () => ({
  reportSilentFallback: (...args: unknown[]) => mockReportSilentFallback(...args),
}));

const mockLoggerWarn = vi.fn();
vi.mock("../../server/logger", () => ({
  default: {
    warn: (...args: unknown[]) => mockLoggerWarn(...args),
    info: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  },
}));

const ORIGINAL_ENV = process.env;
let tmpRoot: string;

beforeEach(() => {
  process.env = { ...ORIGINAL_ENV };
  mockReportSilentFallback.mockReset();
  mockLoggerWarn.mockReset();
  tmpRoot = mkdtempSync(join(tmpdir(), "readyz-test-"));
});

afterEach(() => {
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

  it("route try/catch → 503 (never propagates a throw to the crash handlers)", async () => {
    const { handleReadyzRequest } = await import("../../server/readiness");
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1");
    // Inject a builder that throws — proves the handler's try/catch converts it
    // to a 503 rather than an unhandled rejection (→ process.exit(1) restart).
    handleReadyzRequest(req, res, () => {
      throw new Error("boom");
    });
    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    expect(end).toHaveBeenCalledWith(expect.stringContaining('"ready":false'));
  });
});

describe("verifyWorkspacesMountOnce", () => {
  it("mirrors ONE reportSilentFallback on a not-ready boot", async () => {
    process.env.WORKSPACES_ROOT = join(tmpRoot, "absent"); // not ready
    vi.resetModules();
    const { verifyWorkspacesMountOnce } = await import("../../server/readiness");
    verifyWorkspacesMountOnce();
    verifyWorkspacesMountOnce(); // latched — must not fire twice
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "workspaces-mount", op: "boot-readiness" }),
    );
  });

  it("does NOT report on a ready boot", async () => {
    process.env.WORKSPACES_ROOT = tmpRoot;
    populate(tmpRoot, 1);
    vi.resetModules();
    const { verifyWorkspacesMountOnce } = await import("../../server/readiness");
    verifyWorkspacesMountOnce();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });
});

describe("worktrees and transcripts LUKS enforcement (#13365)", () => {
  function setNodeEnv(val: string): void {
    (process.env as Record<string, string | undefined>).NODE_ENV = val;
  }

  function setupRoots() {
    const workspacesRoot = join(tmpRoot, "workspaces");
    const worktreeRoot = join(tmpRoot, "worktrees");
    const homeDir = join(tmpRoot, "home");
    const transcriptsRoot = join(homeDir, ".claude", "projects");
    mkdirSync(workspacesRoot, { recursive: true });
    mkdirSync(worktreeRoot, { recursive: true });
    mkdirSync(transcriptsRoot, { recursive: true });
    return { workspacesRoot, worktreeRoot, homeDir, transcriptsRoot };
  }

  it("NODE_ENV=production + GIT_DATA_STORE_ENABLED=true: same device + writable → all 4 checks true, ready:true", async () => {
    const { workspacesRoot, worktreeRoot, homeDir, transcriptsRoot } = setupRoots();
    populate(workspacesRoot, 2);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    const { buildReadinessResponse } = await import("../../server/readiness");
    const r = buildReadinessResponse();
    expect(r.ready).toBe(true);
    expect(r.checks.worktrees_on_luks).toBe(true);
    expect(r.checks.worktrees_writable).toBe(true);
    expect(r.checks.transcripts_on_luks).toBe(true);
    expect(r.checks.transcripts_writable).toBe(true);
    // Probes clean up after themselves on both roots
    expect(readdirSync(worktreeRoot).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
    expect(readdirSync(transcriptsRoot).some((n) => n.startsWith(".readyz-probe-"))).toBe(false);
  });

  it("web-2 shape (workspaces_populated:false, all 4 LUKS checks true) → ready:false (503) and NO workspaces-luks-drift Sentry page", async () => {
    const { workspacesRoot, worktreeRoot, homeDir } = setupRoots();
    // workspacesRoot intentionally empty (web-2)
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    const { handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import("../../server/readiness");
    __resetWorktreesLuksAlertForTests();
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);

    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.workspaces_populated).toBe(false);
    expect(body.checks.worktrees_on_luks).toBe(true);
    expect(body.checks.worktrees_writable).toBe(true);
    expect(body.checks.transcripts_on_luks).toBe(true);
    expect(body.checks.transcripts_writable).toBe(true);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("cross-device st_dev mismatch on WORKTREE_ROOT → worktrees_on_luks:false, ready:false, HTTP 503, emits workspaces-luks-drift", async () => {
    const { workspacesRoot, worktreeRoot, homeDir } = setupRoots();
    populate(workspacesRoot, 2);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    const fakeStat = ((p: Parameters<typeof statSync>[0]) => {
      const real = statSync(p);
      if (String(p) === worktreeRoot) {
        return { ...real, dev: real.dev + 999, isDirectory: () => true, isSymbolicLink: () => false };
      }
      return real;
    }) as typeof statSync;

    const { buildReadinessResponse, handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import(
      "../../server/readiness"
    );
    __resetWorktreesLuksAlertForTests();
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res, () => buildReadinessResponse({ statFn: fakeStat }));

    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.worktrees_on_luks).toBe(false);
    expect(body.checks.worktrees_writable).toBe(true);
    expect(body.checks.transcripts_on_luks).toBe(true);
    expect(body.checks.transcripts_writable).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: expect.objectContaining({
          reason: "worktrees_luks_not_mounted",
          worktrees_on_luks: "false",
        }),
      }),
    );
  });

  it("cross-device st_dev mismatch on $HOME/.claude/projects → transcripts_on_luks:false, ready:false, HTTP 503, emits workspaces-luks-drift", async () => {
    const { workspacesRoot, worktreeRoot, homeDir, transcriptsRoot } = setupRoots();
    populate(workspacesRoot, 2);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    const fakeStat = ((p: Parameters<typeof statSync>[0]) => {
      const real = statSync(p);
      if (String(p) === transcriptsRoot) {
        return { ...real, dev: real.dev + 777, isDirectory: () => true, isSymbolicLink: () => false };
      }
      return real;
    }) as typeof statSync;

    const { buildReadinessResponse, handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import(
      "../../server/readiness"
    );
    __resetWorktreesLuksAlertForTests();
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res, () => buildReadinessResponse({ statFn: fakeStat }));

    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.worktrees_on_luks).toBe(true);
    expect(body.checks.transcripts_on_luks).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        tags: expect.objectContaining({
          reason: "worktrees_luks_not_mounted",
          transcripts_on_luks: "false",
        }),
      }),
    );
  });

  it("read-only (0555) WORKTREE_ROOT or absent transcripts root → *_writable:false, ready:false, HTTP 503, emits workspaces-luks-drift", async () => {
    if (process.getuid?.() === 0) return;
    const { workspacesRoot, worktreeRoot, homeDir, transcriptsRoot } = setupRoots();
    populate(workspacesRoot, 2);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    chmodSync(worktreeRoot, 0o555);
    rmSync(transcriptsRoot, { recursive: true, force: true });

    const { handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import("../../server/readiness");
    __resetWorktreesLuksAlertForTests();
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);
    chmodSync(worktreeRoot, 0o755);

    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.worktrees_writable).toBe(false);
    expect(body.checks.transcripts_on_luks).toBe(false);
    expect(body.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "workspaces-luks", op: "workspaces-luks-drift" }),
    );
  });

  it("symlink at WORKTREE_ROOT or $HOME/.claude/projects → refused (*_on_luks:false, *_writable:false, HTTP 503)", async () => {
    const { workspacesRoot, worktreeRoot, homeDir, transcriptsRoot } = setupRoots();
    populate(workspacesRoot, 2);
    const realTarget = join(tmpRoot, "real-target");
    mkdirSync(realTarget, { recursive: true });
    rmSync(worktreeRoot, { recursive: true, force: true });
    symlinkSync(realTarget, worktreeRoot);
    rmSync(transcriptsRoot, { recursive: true, force: true });
    symlinkSync(realTarget, transcriptsRoot);

    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    const { handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import("../../server/readiness");
    __resetWorktreesLuksAlertForTests();
    const { req, res, writeHead, end } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
    handleReadyzRequest(req, res);

    expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    const body = JSON.parse(end.mock.calls[0][0] as string);
    expect(body.ready).toBe(false);
    expect(body.checks.worktrees_on_luks).toBe(false);
    expect(body.checks.worktrees_writable).toBe(false);
    expect(body.checks.transcripts_on_luks).toBe(false);
    expect(body.checks.transcripts_writable).toBe(false);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "workspaces-luks", op: "workspaces-luks-drift" }),
    );
  });

  it("flag OFF or non-production → 4 LUKS checks omitted, legacy behavior preserved", async () => {
    const { workspacesRoot, homeDir } = setupRoots();
    populate(workspacesRoot, 2);
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = join(tmpRoot, "nonexistent-worktrees");
    process.env.HOME = homeDir;

    // Case 1: production + flag OFF
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "";
    const { buildReadinessResponse } = await import("../../server/readiness");
    const rFlagOff = buildReadinessResponse();
    expect(rFlagOff.ready).toBe(true);
    expect(rFlagOff.checks).toEqual({ workspaces_writable: true, workspaces_populated: true });
    expect("worktrees_on_luks" in rFlagOff.checks).toBe(false);

    // Case 2: non-production + flag ON
    setNodeEnv("test");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    const rNonProd = buildReadinessResponse();
    expect(rNonProd.ready).toBe(true);
    expect(rNonProd.checks).toEqual({ workspaces_writable: true, workspaces_populated: true });
    expect("worktrees_on_luks" in rNonProd.checks).toBe(false);
  });

  it("rate-limiting: repeated /internal/readyz failures emit Sentry once within cooldown window", async () => {
    const { workspacesRoot, homeDir } = setupRoots();
    populate(workspacesRoot, 2);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = join(tmpRoot, "missing-wt");
    process.env.HOME = homeDir;

    const { handleReadyzRequest, __resetWorktreesLuksAlertForTests } = await import("../../server/readiness");
    __resetWorktreesLuksAlertForTests();
    for (let i = 0; i < 3; i++) {
      const { req, res, writeHead } = mockReqRes("127.0.0.1", "127.0.0.1:3000");
      handleReadyzRequest(req, res);
      expect(writeHead).toHaveBeenCalledWith(503, expect.any(Object));
    }
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
  });

  it("verifyWorkspacesMountOnce at boot emits warn-level worktrees_luks_probe liveness line on pass (no Sentry) and emits drift on fail", async () => {
    const { workspacesRoot, worktreeRoot, homeDir } = setupRoots();
    populate(workspacesRoot, 1);
    setNodeEnv("production");
    process.env.GIT_DATA_STORE_ENABLED = "true";
    process.env.WORKSPACES_ROOT = workspacesRoot;
    process.env.WORKTREE_ROOT = worktreeRoot;
    process.env.HOME = homeDir;

    vi.resetModules();
    const mod1 = await import("../../server/readiness");
    mod1.__resetWorktreesLuksAlertForTests();
    mod1.verifyWorkspacesMountOnce();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLoggerWarn).toHaveBeenCalledWith(
      "worktrees_luks_probe enforced=1 worktrees_on_luks=1 worktrees_writable=1 transcripts_on_luks=1 transcripts_writable=1",
    );

    // Boot failure case: missing worktreeRoot emits BOTH boot-readiness AND workspaces-luks-drift + warn line
    mockReportSilentFallback.mockReset();
    mockLoggerWarn.mockReset();
    process.env.WORKTREE_ROOT = join(tmpRoot, "missing-wt");
    vi.resetModules();
    const mod2 = await import("../../server/readiness");
    mod2.__resetWorktreesLuksAlertForTests();
    mod2.verifyWorkspacesMountOnce();
    expect(mockLoggerWarn).toHaveBeenCalledWith(
      "worktrees_luks_probe enforced=1 worktrees_on_luks=0 worktrees_writable=0 transcripts_on_luks=1 transcripts_writable=1",
    );
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "workspaces-luks", op: "workspaces-luks-drift" }),
    );
  });
});
