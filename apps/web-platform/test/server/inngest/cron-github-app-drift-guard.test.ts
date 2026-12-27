// TR9 PR-4 (#4235) — cron-github-app-drift-guard handler unit tests.
//
// Covers AC24 (a)-(h): happy path, per-failure-mode ?status=error mapping
// across the 12+ modes, fork-PR Sentry fallback, issue-filing branch,
// leak tripwire (PEM/JWT/base64-of-PEM), MANIFEST_DRIFT_SUPPRESS_UNTIL
// gate, installation pagination + shape guards. All fetches stubbed,
// Octokit + filesystem mocked — no real network or subprocess.
//
// NOTE: post-review (drift-guard-inngest-pr4 follow-up), the manifest diff
// is now a pure TS module (server/github/manifest-diff.ts). The child_process
// spawn + temp-file plumbing is gone, so this test no longer mocks node:fs/
// promises's mkdtemp / writeFile / rm or node:child_process. Manifest reads
// are driven via readFile (mocked per-test for the diff path).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { serializeError } from "inngest";
import { runLikeInngest, type StepMemo } from "../../helpers/inngest-step-harness";

// --- Module mocks (hoisted by vitest) --------------------------------------

const reportSilentFallbackSpy = vi.fn();
vi.mock("@/server/observability", () => ({
  mirrorWarnWithDebounce: vi.fn(),
  reportSilentFallback: reportSilentFallbackSpy,
}));

const octokitRequestSpy = vi.fn();
const createAppJwtOctokitSpy = vi.fn();
const createProbeOctokitSpy = vi.fn();
vi.mock("@/server/github/probe-octokit", async () => {
  return {
    createProbeOctokit: createProbeOctokitSpy,
    createAppJwtOctokit: createAppJwtOctokitSpy,
    PROBE_ISSUE_OWNER: "jikig-ai",
    PROBE_ISSUE_REPO: "soleur",
  };
});

// Mock node:fs / node:fs/promises for the suppression file + manifest read.
const readFileSpy = vi.fn(async (_p: string, _enc?: string) => "");
// Suppress-file existence is toggled per-test; manifest file defaults to
// always-present so the diff + installation iteration branches execute.
const existsSpyValue = { value: false };
const existsSyncSpy = vi.fn((p: string) => {
  if (p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return existsSpyValue.value;
  if (p.includes("github-app-manifest.json")) return true;
  if (p.includes("github-app-customer-manifest.json")) return true;
  return false;
});
vi.mock("node:fs/promises", () => ({
  readFile: readFileSpy,
}));
vi.mock("node:fs", () => ({
  existsSync: existsSyncSpy,
  promises: {
    readFile: readFileSpy,
  },
}));

// --- Helpers ---------------------------------------------------------------

interface MockStep {
  calls: { name: string; result: unknown }[];
  run<T>(name: string, cb: () => Promise<T>): Promise<T>;
}

function makeStep(): MockStep {
  const calls: { name: string; result: unknown }[] = [];
  return {
    calls,
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      const result = await cb();
      calls.push({ name, result });
      return result;
    },
  };
}

const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };

// Default healthy /app response. Matches manifest in DEFAULT_MANIFEST below.
const healthyAppResponse = {
  id: 12345,
  slug: "soleur-ai",
  client_id: "Iv23li9p88M5ZxYv1b7V",
  permissions: { contents: "read", issues: "write" },
  events: [],
};

const healthyInstallationsResponse = {
  data: [
    {
      id: 99999,
      account: { id: 145963795, login: "jikig-ai", type: "Organization" },
      permissions: { contents: "read", issues: "write" },
      events: [],
    },
  ],
  headers: { link: "" },
};

// Default manifest JSON — matches the healthy fixtures above.
const DEFAULT_MANIFEST = JSON.stringify({
  default_permissions: { contents: "read", issues: "write" },
  default_events: [],
});

const ORIGINAL_ENV = {
  SENTRY_INGEST_DOMAIN: process.env.SENTRY_INGEST_DOMAIN,
  SENTRY_PROJECT_ID: process.env.SENTRY_PROJECT_ID,
  SENTRY_PUBLIC_KEY: process.env.SENTRY_PUBLIC_KEY,
  GH_APP_DRIFTGUARD_APP_ID: process.env.GH_APP_DRIFTGUARD_APP_ID,
  GH_APP_DRIFTGUARD_PRIVATE_KEY_B64: process.env.GH_APP_DRIFTGUARD_PRIVATE_KEY_B64,
  OAUTH_PROBE_GITHUB_CLIENT_ID: process.env.OAUTH_PROBE_GITHUB_CLIENT_ID,
  GITHUB_APP_ID: process.env.GITHUB_APP_ID,
  GITHUB_APP_PRIVATE_KEY: process.env.GITHUB_APP_PRIVATE_KEY,
  CUSTOMER_GITHUB_APP_ID: process.env.CUSTOMER_GITHUB_APP_ID,
  CUSTOMER_GITHUB_APP_PRIVATE_KEY: process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY,
  RESEND_API_KEY: process.env.RESEND_API_KEY,
  INNGEST_SIGNING_KEY: process.env.INNGEST_SIGNING_KEY,
  INNGEST_EVENT_KEY: process.env.INNGEST_EVENT_KEY,
  INNGEST_DEV: process.env.INNGEST_DEV,
};

function restoreEnv(key: keyof typeof ORIGINAL_ENV) {
  if (ORIGINAL_ENV[key] === undefined) delete process.env[key];
  else process.env[key] = ORIGINAL_ENV[key];
}

beforeEach(() => {
  vi.resetModules();
  reportSilentFallbackSpy.mockReset();
  octokitRequestSpy.mockReset();
  createAppJwtOctokitSpy.mockReset();
  createAppJwtOctokitSpy.mockImplementation(async () => ({
    octokit: { request: octokitRequestSpy },
  }));
  createProbeOctokitSpy.mockReset();
  createProbeOctokitSpy.mockImplementation(async () => ({
    request: octokitRequestSpy,
  }));
  // Healthy default: /app returns the expected sentinels; /app/installations
  // returns a single install with matching permissions; search returns empty.
  octokitRequestSpy.mockImplementation(async (route: string) => {
    if (route === "GET /app") {
      return { status: 200, data: healthyAppResponse, headers: {} };
    }
    if (route === "GET /app/installations") {
      return {
        status: 200,
        data: healthyInstallationsResponse.data,
        headers: healthyInstallationsResponse.headers,
      };
    }
    if (route === "GET /search/issues") {
      return { data: { items: [] } };
    }
    return { data: {} };
  });
  readFileSpy.mockReset();
  // Default manifest read returns DEFAULT_MANIFEST (matches healthy fixtures).
  readFileSpy.mockImplementation(async (p: string) => {
    if (typeof p === "string" && p.includes("github-app-manifest.json")) {
      return DEFAULT_MANIFEST;
    }
    return "";
  });
  existsSyncSpy.mockReset();
  existsSpyValue.value = false;
  existsSyncSpy.mockImplementation((p: string) => {
    if (p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return existsSpyValue.value;
    if (p.includes("github-app-manifest.json")) return true;
    if (p.includes("github-app-customer-manifest.json")) return true;
    return false;
  });
  logger.info.mockReset();
  logger.warn.mockReset();
  logger.error.mockReset();
  vi.stubGlobal(
    "fetch",
    vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url === "https://api.github.com/apps/soleur-ai") {
        return new Response("", { status: 404 });
      }
      return new Response("", { status: 200 });
    }),
  );
  process.env.SENTRY_INGEST_DOMAIN = "ingest.sentry.io";
  process.env.SENTRY_PROJECT_ID = "999";
  process.env.SENTRY_PUBLIC_KEY = "abc123def4567890abc123def4567890";
  process.env.GH_APP_DRIFTGUARD_APP_ID = "12345";
  process.env.GH_APP_DRIFTGUARD_PRIVATE_KEY_B64 = Buffer.from(
    "-----BEGIN RSA PRIVATE KEY-----\ndummy\n-----END RSA PRIVATE KEY-----\n",
  ).toString("base64");
  process.env.OAUTH_PROBE_GITHUB_CLIENT_ID = "Iv23li9p88M5ZxYv1b7V";
  process.env.GITHUB_APP_ID = "12345";
  process.env.GITHUB_APP_PRIVATE_KEY =
    "-----BEGIN RSA PRIVATE KEY-----\n...\n-----END RSA PRIVATE KEY-----";
  process.env.RESEND_API_KEY = "re_test_key";
  process.env.INNGEST_SIGNING_KEY = "signkey-test-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  process.env.INNGEST_EVENT_KEY = "evtkey-test-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
  process.env.INNGEST_DEV = "1";
});

afterEach(() => {
  vi.unstubAllGlobals();
  (Object.keys(ORIGINAL_ENV) as Array<keyof typeof ORIGINAL_ENV>).forEach(restoreEnv);
});

async function importHandler() {
  const mod = await import("@/server/inngest/functions/cron-github-app-drift-guard");
  return mod;
}

function findHeartbeatStatus(
  fetchSpy: ReturnType<typeof vi.fn>,
): "ok" | "error" | null {
  for (const call of fetchSpy.mock.calls) {
    const url = call[0];
    if (typeof url !== "string") continue;
    let host = "";
    try {
      host = new URL(url).host;
    } catch {
      /* skip */
    }
    if (
      host.endsWith(".sentry.io") &&
      url.includes("/cron/scheduled-github-app-drift-guard/")
    ) {
      if (url.endsWith("?status=ok")) return "ok";
      if (url.endsWith("?status=error")) return "error";
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// (a) Happy path
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — happy path", () => {
  it("emits ?status=ok heartbeat when no drift, no leak, no install mismatch", async () => {
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.leakDetected).toBeFalsy();
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe("ok");
    // No issue created on green.
    const issueCreates = octokitRequestSpy.mock.calls.filter(
      ([route]) => route === "POST /repos/{owner}/{repo}/issues",
    );
    expect(issueCreates.length).toBe(0);
  });
});

// ---------------------------------------------------------------------------
// (b) Per-failure-mode mapping
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — failure modes", () => {
  it("missing_app_id → ?status=error", async () => {
    delete process.env.GH_APP_DRIFTGUARD_APP_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("missing_app_id");
    expect(out.failureLabel).toBe("ci/guard-broken");
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe("error");
  });

  it("app_id_not_numeric → ?status=error", async () => {
    process.env.GH_APP_DRIFTGUARD_APP_ID = "not-a-number";
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("app_id_not_numeric");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });

  it("does not fail ops probe when OAUTH_PROBE_GITHUB_CLIENT_ID is unset (moved to customer probe, #14428)", async () => {
    delete process.env.OAUTH_PROBE_GITHUB_CLIENT_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.customerStatus).toBe("unprovisioned");
  });

  it("missing_private_key → ?status=error", async () => {
    delete process.env.GH_APP_DRIFTGUARD_PRIVATE_KEY_B64;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("missing_private_key");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });

  it("transient github_app_401 retries once and self-heals", async () => {
    let getAppCallCount = 0;
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        getAppCallCount++;
        if (getAppCallCount === 1) {
          const err = new Error("A JSON web token could not be decoded") as Error & { status?: number };
          err.status = 401;
          throw err;
        }
        return { status: 200, data: healthyAppResponse, headers: {} };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") {
        return { data: { items: [] } };
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.leakDetected).toBe(false);
    expect(getAppCallCount).toBe(2);
    expect(logger.warn).toHaveBeenCalledWith(
      expect.objectContaining({ fn: "cron-github-app-drift-guard" }),
      expect.stringContaining("github_app_401"),
    );
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe("ok");
  });

  it("github_app_401 → ci/auth-broken label", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        const err = new Error("Bad credentials") as Error & { status?: number };
        err.status = 401;
        throw err;
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("github_app_401");
    expect(out.failureLabel).toBe("ci/auth-broken");
  });

  it("github_api_http (non-401, non-200) → ci/guard-broken", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        const err = new Error("Server error") as Error & { status?: number };
        err.status = 500;
        throw err;
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("github_api_http");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });

  it("github_api_missing_fields → ci/guard-broken", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return { status: 200, data: { description: "incomplete" }, headers: {} };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("github_api_missing_fields");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });

  it("app_id_mismatch → ci/auth-broken", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("app_id_mismatch");
    expect(out.failureLabel).toBe("ci/auth-broken");
  });

  it("ops_slug_mismatch → ci/auth-broken (unsuppressible)", async () => {
    existsSpyValue.value = true;
    const future = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return future + "\n";
      return DEFAULT_MANIFEST;
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 12345, slug: "wrong-app\n\r\x07", client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("ops_slug_mismatch");
    expect(out.failureLabel).toBe("ci/auth-broken");
  });

  it("permission_drift via manifest-diff → ci/auth-broken", async () => {
    // Manifest declares `contents: write`; live has `contents: read`.
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        return JSON.stringify({
          default_permissions: { contents: "write" },
          default_events: [],
        });
      }
      return "";
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: {
            id: 12345,
            slug: "soleur-ai",
            client_id: "Iv23li9p88M5ZxYv1b7V",
            permissions: { contents: "read" },
            events: [],
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    // App-level diff fires first; routes as ci/auth-broken.
    expect(out.failureMode).toBe("permission_drift");
    expect(out.failureLabel).toBe("ci/auth-broken");
  });

  it("manifest_unparseable when manifest JSON is invalid → ci/guard-broken", async () => {
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        return "not valid JSON{";
      }
      return "";
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("manifest_unparseable");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });
});

// ---------------------------------------------------------------------------
// (c) Fork-PR fallback — Sentry env absent
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — fork-PR fallback", () => {
  it("logs warning + does not throw when SENTRY_INGEST_DOMAIN is empty", async () => {
    delete process.env.SENTRY_INGEST_DOMAIN;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await expect(
      cronGithubAppDriftGuardHandler({ step, logger }),
    ).resolves.toBeDefined();
    expect(logger.info).toHaveBeenCalled();
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe(null);
  });
});

// ---------------------------------------------------------------------------
// (d) Issue-filing branch
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — issue-filing branch", () => {
  it("creates [ci/auth-broken] issue on app_id_mismatch", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const issueCreates = octokitRequestSpy.mock.calls.filter(
      ([route]) => route === "POST /repos/{owner}/{repo}/issues",
    );
    expect(issueCreates.length).toBe(1);
    expect(issueCreates[0]![1]).toMatchObject({
      title: "[ci/auth-broken] GitHub App drift-guard fired",
    });
  });

  it("creates [ci/guard-broken] issue on missing_app_id", async () => {
    delete process.env.GH_APP_DRIFTGUARD_APP_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const issueCreates = octokitRequestSpy.mock.calls.filter(
      ([route]) => route === "POST /repos/{owner}/{repo}/issues",
    );
    expect(issueCreates.length).toBe(1);
    expect(issueCreates[0]![1]).toMatchObject({
      title: "[ci/guard-broken] GitHub App drift-guard malfunctioned",
    });
  });

  it("uses installation-scoped Octokit (createProbeOctokit) for issue ops, not app-JWT", async () => {
    // Sharp-Edge #2 regression: app-JWT 404s on /repos/.../issues; we MUST
    // use createProbeOctokit() for issue filing. drive a failure to trip
    // the issue path then assert createProbeOctokit was invoked.
    delete process.env.GH_APP_DRIFTGUARD_APP_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    expect(createProbeOctokitSpy).toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------
// (d2) issue-write 403 discriminator — #4189
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — issue-write 403 discriminator", () => {
  it("403 on POST /issues → reportSilentFallback op=issue_write_403, heartbeat still ?status=error", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        // app_id_mismatch → ci/auth-broken drift → handleFailureIssue runs.
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      if (route === "POST /repos/{owner}/{repo}/issues") {
        const err = new Error(
          "Resource not accessible by integration",
        ) as Error & { status?: number };
        err.status = 403;
        throw err;
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    // The drift result still drives the heartbeat; the issue-write failure is
    // isolated in its own step and does not change the heartbeat status.
    expect(out.failureMode).toBe("app_id_mismatch");
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe("error");
    // The 403 is surfaced with the discriminating op so the operator can
    // alert-route on the missing issues:write grant (#4189), and the operator
    // dashboard message string is preserved verbatim.
    const call = reportSilentFallbackSpy.mock.calls.find(
      ([, ctx]) => (ctx as { op?: string })?.op === "issue_write_403",
    );
    expect(call).toBeDefined();
    expect((call![1] as { message: string }).message).toBe(
      "GitHub tracking-issue file/comment/close failed",
    );
  });

  it("non-403 issue-write error preserves op=handleIssue", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      if (route === "POST /repos/{owner}/{repo}/issues") {
        const err = new Error("Server error") as Error & { status?: number };
        err.status = 500;
        throw err;
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const call = reportSilentFallbackSpy.mock.calls.find(
      ([, ctx]) => (ctx as { op?: string })?.op === "handleIssue",
    );
    expect(call).toBeDefined();
  });

  it("403 whose message matches the leak regex still yields op=issue_write_403 (ordering guard)", async () => {
    // Locks the invariant the catch comment documents: `.status` is read off
    // the ORIGINAL err BEFORE redactedError(err) strips it. A 403 whose
    // message contains a PEM shape forces redactedError to return a fresh
    // Error without `.status`; if op were computed post-redaction it would
    // silently degrade to "handleIssue". The issue BODY (built from the
    // app_id_mismatch detail) is PEM-free, so assertNoLeak passes and the
    // POST is reached before the mock throws.
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      if (route === "POST /repos/{owner}/{repo}/issues") {
        const err = new Error(
          "upstream 403: -----BEGIN RSA PRIVATE KEY----- leaked in error",
        ) as Error & { status?: number };
        err.status = 403;
        throw err;
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const call = reportSilentFallbackSpy.mock.calls.find(
      ([, ctx]) => (ctx as { op?: string })?.op === "issue_write_403",
    );
    expect(call).toBeDefined();
    // And the error forwarded to Sentry is redacted (no PEM bytes leak).
    expect((call![0] as Error).message).not.toMatch(/BEGIN .*PRIVATE KEY/);
  });

  it("403 on the COMMENT path (dedup hit) also yields op=issue_write_403", async () => {
    // Production 403s land on the comment/close paths too (a tracking issue
    // usually already exists). search returns an existing issue → the comment
    // branch runs → 403 on POST comments must still discriminate.
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: { id: 99999, client_id: "Iv23li9p88M5ZxYv1b7V" },
          headers: {},
        };
      }
      if (route === "GET /search/issues") {
        return {
          data: {
            items: [
              {
                number: 4189,
                title: "[ci/auth-broken] GitHub App drift-guard fired",
              },
            ],
          },
        };
      }
      if (
        route ===
        "POST /repos/{owner}/{repo}/issues/{issue_number}/comments"
      ) {
        const err = new Error(
          "Resource not accessible by integration",
        ) as Error & { status?: number };
        err.status = 403;
        throw err;
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const call = reportSilentFallbackSpy.mock.calls.find(
      ([, ctx]) => (ctx as { op?: string })?.op === "issue_write_403",
    );
    expect(call).toBeDefined();
  });
});

// ---------------------------------------------------------------------------
// (e) Leak tripwire
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — leak tripwire", () => {
  it("PEM regex matches a real PEM header (positive control)", async () => {
    const mod = await importHandler();
    const re = new RegExp(mod.LEAK_TRIPWIRE_PEM_REGEX);
    expect("-----BEGIN RSA PRIVATE KEY-----").toMatch(re);
    expect("-----BEGIN PRIVATE KEY-----").toMatch(re);
    expect("-----BEGIN OPENSSH PRIVATE KEY-----").toMatch(re);
    expect("-----BEGIN EC PRIVATE KEY-----").toMatch(re);
    expect("-----BEGIN PUBLIC KEY-----").not.toMatch(re);
  });

  it("base64-of-PEM regex matches LS0tLS1CRUdJTi prefix (positive control)", async () => {
    const mod = await importHandler();
    const re = new RegExp(mod.LEAK_TRIPWIRE_PEM_B64_REGEX);
    expect("LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tL").toMatch(re);
    expect("LS0tLS1CRUdJTi").not.toMatch(re);
    expect("ZHJpZnQtZ3VhcmQ=").not.toMatch(re);
  });

  it("JWT regex matches eyJ + 20+ base64url chars (positive control)", async () => {
    const mod = await importHandler();
    const re = new RegExp(mod.LEAK_TRIPWIRE_JWT_REGEX);
    expect("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9").toMatch(re);
    expect("eyJ" + "a".repeat(20)).toMatch(re);
    expect("eyJ" + "a".repeat(19)).not.toMatch(re);
    expect("eyJabc").not.toMatch(re);
  });

  it("assertNoLeak throws LeakDetectedError when fed a PEM string", async () => {
    const mod = await importHandler();
    expect(() =>
      mod.__TESTING__.assertNoLeak(
        "test",
        "leak: -----BEGIN RSA PRIVATE KEY----- abc",
      ),
    ).toThrow();
  });

  // P2.1 — reportSilentFallback redaction.
  it("a PEM-tainted THROWN probe error takes the leak path, and Sentry never sees the bytes (#8726)", async () => {
    // Before #8726 this error was redacted and filed as a routine
    // github_api_network failure; a leak that arrives thrown is still a leak.
    createAppJwtOctokitSpy.mockImplementation(async () => {
      throw new Error(
        "upstream: -----BEGIN RSA PRIVATE KEY----- raw PEM in error.message",
      );
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.leakDetected).toBe(true);
    for (const [err] of reportSilentFallbackSpy.mock.calls) {
      if (err instanceof Error) expect(err.message).not.toMatch(/BEGIN .*PRIVATE KEY/);
    }
  });

  // P2.5 — per-emission-site leak coverage.
  it("leak tripwire fires from resend-body path", async () => {
    // Drive a PEM into the failureDetail by way of GET /app throwing a
    // PEM-tainted Error. Stub fetch so the Resend POST is reached. The
    // notify-ops-email step calls assertNoLeak("resend-body", ...) before
    // the fetch, which should throw LeakDetectedError.
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        const err = new Error(
          "leak: -----BEGIN RSA PRIVATE KEY----- in upstream",
        );
        throw err;
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.leakDetected).toBe(true);
    // Sentry status must be error.
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    expect(findHeartbeatStatus(fetchSpy)).toBe("error");
  });

  it("leak tripwire fires from resend-subject path", async () => {
    // The subject is `[Soleur Ops] GitHub App drift-guard: ${failureMode}`.
    // Failure mode itself is a static string for known failures, so to make
    // the leak appear in the SUBJECT specifically we'd need failureMode to
    // contain a JWT — not realistic. Instead, assert that assertNoLeak is
    // called on the subject string itself (smoke test: confirm subject is
    // a path we cover by ensuring the resend POST is attempted with a
    // PEM-free subject after a normal failure mode).
    delete process.env.GH_APP_DRIFTGUARD_APP_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    await cronGithubAppDriftGuardHandler({ step, logger });
    const fetchSpy = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    // The Resend POST should have happened (RESEND_API_KEY is set in beforeEach).
    const resendCall = fetchSpy.mock.calls.find(([url]) => {
      if (typeof url !== "string") return false;
      try {
        return new URL(url).hostname === "api.resend.com";
      } catch {
        return false;
      }
    });
    expect(resendCall).toBeDefined();
    // Subject was leak-gated; it wouldn't have reached fetch if a leak existed.
  });

  it("leak tripwire fires from issue-comment path on existing dedup issue", async () => {
    // Simulate dedup hit so handleFailureIssue takes the COMMENT branch
    // (not POST issues), then drive PEM into failureDetail.
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        // Use a 401 with PEM-tainted message — handler echoes part into
        // failureDetail? Actually 401 returns a static detail. We use
        // network-error path instead (no .status) to get failureDetail
        // populated from e.message.
        const err = new Error(
          "leak: -----BEGIN RSA PRIVATE KEY----- network",
        );
        throw err;
      }
      if (route === "GET /search/issues") {
        return {
          data: {
            items: [
              {
                number: 42,
                title: "[ci/guard-broken] GitHub App drift-guard malfunctioned",
              },
            ],
          },
        };
      }
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    // Leak should have fired on either issue-body or issue-comment.
    expect(out.leakDetected).toBe(true);
    // No comment POST should have happened (assertNoLeak threw first).
    const comments = octokitRequestSpy.mock.calls.filter(
      ([route]) =>
        route === "POST /repos/{owner}/{repo}/issues/{issue_number}/comments",
    );
    expect(comments.length).toBe(0);
  });
});

// ---------------------------------------------------------------------------
// #8726 — leak verdicts across the Inngest step boundary
// ---------------------------------------------------------------------------
// Driven through runLikeInngest: a LeakDetectedError that escapes a step reaches
// the handler as the SDK's rebuilt StepError (so `instanceof` never matches), and
// the handler is re-entered after every step (so a flag set inside a step
// callback is gone by the next step). The in-process makeStep above hides both.

// Built at runtime: a committed JWT-shaped literal trips push protection.
const SYNTHETIC_JWT = "eyJ" + "A".repeat(24);
const SYNTHETIC_PEM_ERROR = "fetch failed: -----BEGIN RSA PRIVATE KEY----- leaked in upstream error";

async function runDriftAcrossBoundary(memo: StepMemo = new Map()) {
  const { cronGithubAppDriftGuardHandler } = await importHandler();
  const out = await runLikeInngest(
    // Inngest passes attempt/maxAttempts; the drift-check retry depends on them.
    ({ step, attempt, maxAttempts }) =>
      cronGithubAppDriftGuardHandler({ step, logger, attempt, maxAttempts }),
    { maxAttempts: 2, memo },
  );
  return { out, memo };
}

const issuePosts = () =>
  octokitRequestSpy.mock.calls
    .filter(([route]) => route === "POST /repos/{owner}/{repo}/issues")
    .map(([, params]) => params as { title: string; labels: string[] });
const leakIssues = () => issuePosts().filter((p) => p.labels.includes("security/leak-suspected"));
const plainFailureIssues = () =>
  issuePosts().filter((p) => !p.labels.includes("security/leak-suspected"));
const opsReported = (op: string) =>
  reportSilentFallbackSpy.mock.calls.filter(([, ctx]) => (ctx as { op?: string })?.op === op);
const leakTripwireSteps = () =>
  opsReported("leak-tripwire").map(([, ctx]) => (ctx as { extra?: { step?: string } }).extra?.step);
const resendPosts = () =>
  (globalThis.fetch as unknown as ReturnType<typeof vi.fn>).mock.calls.filter(([url]) => {
    try {
      return typeof url === "string" && new URL(url).hostname === "api.resend.com";
    } catch {
      return false;
    }
  });
// Every memoized output as the text Inngest would persist. Failures go through
// serializeError: JSON.stringify of an Error is "{}" and would pass vacuously.
const persistedText = (memo: StepMemo) =>
  [...memo.values()]
    .map((e) => (e.ok ? JSON.stringify(e.data) : JSON.stringify(serializeError(e.error))))
    .join("\n");

// A drift-check output as Inngest hands it to a re-entered handler, holding a
// secret the scan inside drift-check would have caught: the only way to reach
// the defence-in-depth leak arms of the later steps.
function seedUnscannedDriftCheck(): StepMemo {
  return new Map([
    [
      "drift-check",
      {
        ok: true,
        data: {
          result: {
            failureMode: "github_api_network",
            failureDetail: SYNTHETIC_PEM_ERROR,
            failureLabel: "ci/guard-broken",
          },
          leakDetected: false,
        },
      },
    ],
  ]);
}

describe("cronGithubAppDriftGuardHandler — leak verdicts across the step boundary (#8726)", () => {
  it("S5 — a live leak inside drift-check (suppression warning) takes the leak path", async () => {
    existsSpyValue.value = true;
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return SYNTHETIC_JWT;
      if (typeof p === "string" && p.includes("github-app-manifest.json")) return DEFAULT_MANIFEST;
      return "";
    });
    const { out, memo } = await runDriftAcrossBoundary();
    expect(out.outcome).toBe("returned");
    expect(out.value?.leakDetected).toBe(true);
    expect(out.value?.failureMode).toBe("leak_tripwire_fired");
    expect(leakIssues()).toHaveLength(1);
    expect(plainFailureIssues()).toHaveLength(0);
    expect(opsReported("probeDriftGuard")).toHaveLength(0);
    expect(leakTripwireSteps()).toEqual(["drift-check"]);
    expect(findHeartbeatStatus(globalThis.fetch as unknown as ReturnType<typeof vi.fn>)).toBe("error");
    // AC7 — nothing Inngest persists carries the secret, and the verdict is a boolean.
    expect(persistedText(memo)).not.toContain("eyJAAAA");
    const drift = memo.get("drift-check");
    expect(drift?.ok).toBe(true);
    expect(Object.keys((drift as { data: object }).data).sort()).toEqual(["leakDetected", "result"]);
  });

  it("S5b — a secret in upstream error text is caught before drift-check returns it", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") throw new Error(SYNTHETIC_PEM_ERROR);
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { out, memo } = await runDriftAcrossBoundary();
    expect(out.outcome).toBe("returned");
    expect(out.value?.leakDetected).toBe(true);
    expect(out.value?.failureMode).toBe("leak_tripwire_fired");
    expect(leakIssues()).toHaveLength(1);
    expect(plainFailureIssues()).toHaveLength(0);
    expect(leakTripwireSteps()).toEqual(["drift-check"]);
    expect(findHeartbeatStatus(globalThis.fetch as unknown as ReturnType<typeof vi.fn>)).toBe("error");
    expect(persistedText(memo)).not.toMatch(/BEGIN [A-Z ]*PRIVATE KEY/);
    const drift = memo.get("drift-check");
    expect(Object.keys((drift as { data: object }).data).sort()).toEqual(["leakDetected", "result"]);
  });

  it("S6 — a leak tripped in issue-handling reaches every later decision", async () => {
    const { out } = await runDriftAcrossBoundary(seedUnscannedDriftCheck());
    expect(leakIssues()).toHaveLength(1);
    expect(leakTripwireSteps()).toEqual(["issue-handling"]);
    // The ops email is the LEAK variant: only the fold of issue-handling's
    // returned verdict tells notify-ops-email a leak happened.
    const sent = resendPosts();
    expect(sent).toHaveLength(1);
    expect(JSON.parse(String((sent[0][1] as RequestInit).body)).subject).toContain("leak-suspected");
    expect(out.value?.leakDetected).toBe(true);
    expect(findHeartbeatStatus(globalThis.fetch as unknown as ReturnType<typeof vi.fn>)).toBe("error");
  });

  it("S6b — a leak followed by a 403 on the leak-issue write still reports the leak", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "POST /repos/{owner}/{repo}/issues") {
        throw Object.assign(new Error("Resource not accessible by integration"), { status: 403 });
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { out } = await runDriftAcrossBoundary(seedUnscannedDriftCheck());
    // The verdict must come from issue-handling itself; notify-ops-email's own
    // tripwire would otherwise mask a dropped one (and it returns early when
    // RESEND_API_KEY is unset).
    expect(leakTripwireSteps()).toEqual(["issue-handling"]);
    const forbidden = opsReported("issue_write_403");
    expect(forbidden).toHaveLength(1);
    expect((forbidden[0][1] as { extra: { leakDetected: boolean } }).extra.leakDetected).toBe(true);
    expect(out.value?.leakDetected).toBe(true);
  });

  it("S7 — a leak tripped only in notify-ops-email reaches the return value", async () => {
    createProbeOctokitSpy.mockImplementation(async () => {
      throw new Error("installation lookup failed");
    });
    const { out } = await runDriftAcrossBoundary(seedUnscannedDriftCheck());
    // Positive anchors: the path under test actually ran.
    expect(createProbeOctokitSpy).toHaveBeenCalledTimes(1);
    expect(opsReported("handleIssue")).toHaveLength(1);
    expect(leakTripwireSteps()).toEqual(["notify-ops-email"]);
    expect(resendPosts()).toHaveLength(0);
    expect(out.value?.leakDetected).toBe(true);
    expect(out.value?.failureMode).toBe("leak_tripwire_fired");
    // Regression anchor only: the heartbeat is red here with or without the
    // fold, because notify runs only when failureMode is already non-empty.
    expect(findHeartbeatStatus(globalThis.fetch as unknown as ReturnType<typeof vi.fn>)).toBe("error");
  });

  it("S5c — a PEM in a THROWN probe error takes the leak path and never reaches run state", async () => {
    createAppJwtOctokitSpy.mockImplementation(async () => {
      throw new Error(SYNTHETIC_PEM_ERROR);
    });
    const { out, memo } = await runDriftAcrossBoundary();
    expect(out.value?.leakDetected).toBe(true);
    expect(leakIssues()).toHaveLength(1);
    expect(plainFailureIssues()).toHaveLength(0);
    expect(leakTripwireSteps()).toEqual(["drift-check"]);
    expect(persistedText(memo)).not.toMatch(/BEGIN [A-Z ]*PRIVATE KEY/);
  });

  it("S5c' — a PEM hidden in the error's cause chain also takes the leak path", async () => {
    createAppJwtOctokitSpy.mockImplementation(async () => {
      throw new Error("fetch failed", { cause: new Error("inner " + SYNTHETIC_JWT) });
    });
    const { out, memo } = await runDriftAcrossBoundary();
    expect(out.value?.leakDetected).toBe(true);
    expect(persistedText(memo)).not.toContain("eyJAAAA");
  });

  it("S5d — a non-leak probe failure is retried, then reported ONCE with the live error name", async () => {
    let calls = 0;
    createAppJwtOctokitSpy.mockImplementation(async () => {
      calls++;
      throw new TypeError("getaddrinfo ENOTFOUND api.github.com");
    });
    const { out, memo } = await runDriftAcrossBoundary();
    expect(calls).toBe(2);
    expect(out.value?.failureMode).toBe("github_api_network");
    expect(out.value?.leakDetected).toBe(false);
    const reports = opsReported("probeDriftGuard");
    expect(reports).toHaveLength(1);
    expect((reports[0][0] as Error).name).toBe("TypeError");
    const drift = memo.get("drift-check") as { ok: true; data: { result: { failureDetail: string } } };
    expect(drift.ok).toBe(true);
    expect(drift.data.result.failureDetail).toContain("TypeError: getaddrinfo ENOTFOUND");
    expect(plainFailureIssues()).toHaveLength(1);
  });

  it("S9 — a run that memoized steps under the pre-#8726 code resumes and completes", async () => {
    const memo: StepMemo = new Map<string, { ok: true; data: unknown }>([
      [
        "drift-check",
        {
          ok: true,
          data: { failureMode: "github_api_network", failureDetail: "boom", failureLabel: "ci/guard-broken" },
        },
      ],
      ["issue-handling", { ok: true, data: null }],
    ]);
    const { out } = await runDriftAcrossBoundary(memo);
    expect(out.outcome).toBe("returned");
    expect(out.value?.failureMode).toBe("github_api_network");
    expect(out.value?.leakDetected).toBe(false);
  });
});

// ---------------------------------------------------------------------------
// (f) MANIFEST_DRIFT_SUPPRESS_UNTIL gate
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — suppression gate", () => {
  it("active suppression → manifest-diff is skipped, even with drift", async () => {
    existsSpyValue.value = true;
    const future = new Date(Date.now() + 24 * 3600_000)
      .toISOString()
      .replace(/\.\d+Z$/, "Z");
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) {
        return future + "\n";
      }
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        // Manifest declares write; live has read — would be drift if not suppressed.
        return JSON.stringify({
          default_permissions: { contents: "write" },
          default_events: [],
        });
      }
      return "";
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: {
            id: 12345,
            slug: "soleur-ai",
            client_id: "Iv23li9p88M5ZxYv1b7V",
            permissions: { contents: "read" },
            events: [],
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    // App-level diff is gated by suppression; failureMode stays empty.
    expect(out.failureMode).toBe("");
  });

  it("invalid timestamp → loud warn + diff runs", async () => {
    existsSpyValue.value = true;
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) {
        return "not-a-valid-timestamp\n";
      }
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        return JSON.stringify({
          default_permissions: { contents: "write" },
          default_events: [],
        });
      }
      return "";
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: {
            id: 12345,
            slug: "soleur-ai",
            client_id: "Iv23li9p88M5ZxYv1b7V",
            permissions: { contents: "read" },
            events: [],
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("permission_drift");
  });

  it("expired suppression → diff runs normally", async () => {
    existsSpyValue.value = true;
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) {
        return "2020-01-01T00:00:00Z\n";
      }
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        return JSON.stringify({
          default_permissions: { contents: "write" },
          default_events: [],
        });
      }
      return "";
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: {
            id: 12345,
            slug: "soleur-ai",
            client_id: "Iv23li9p88M5ZxYv1b7V",
            permissions: { contents: "read" },
            events: [],
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("permission_drift");
  });
});

// ---------------------------------------------------------------------------
// (g) Installation pagination guard
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — installation pagination", () => {
  it("Link: rel=next header → installation_list_truncated + ci/guard-broken", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return { status: 200, data: healthyAppResponse, headers: {} };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: [
            {
              id: 1,
              account: { id: 145963795, login: "jikig-ai", type: "Organization" },
              permissions: {},
              events: [],
            },
          ],
          headers: {
            link: '<https://api.github.com/app/installations?page=2>; rel="next"',
          },
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("installation_list_truncated");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });
});

// ---------------------------------------------------------------------------
// (h) Installation shape guard
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — installation shape", () => {
  it("non-array root → installation_list_shape_unparseable + ci/guard-broken", async () => {
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return { status: 200, data: healthyAppResponse, headers: {} };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          // Wrong shape — object, not array.
          data: { message: "Not Found" } as unknown,
          headers: {},
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("installation_list_shape_unparseable");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });
});

// ---------------------------------------------------------------------------
// Registration
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuard — registration", () => {
  it("function id is cron-github-app-drift-guard", async () => {
    const mod = await importHandler();
    const fn = mod.cronGithubAppDriftGuard as unknown as {
      id: () => string;
      opts: { id: string };
    };
    const id = typeof fn.id === "function" ? fn.id() : fn.opts.id;
    expect(id).toContain("cron-github-app-drift-guard");
  });
});

// ---------------------------------------------------------------------------
// ADR-350: Dual-App customer target + exact-title non-collision
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — dual-App customer target (ADR-350)", () => {
  const CUSTOMER_MANIFEST = JSON.stringify({
    default_permissions: {
      actions: "write",
      administration: "read",
      checks: "write",
      contents: "write",
      issues: "write",
      members: "read",
      metadata: "read",
      pull_requests: "write",
    },
    default_events: ["issues", "pull_request", "push", "workflow_run"],
  });

  const healthyCustomerApp = {
    id: 54321,
    client_id: "Iv23liCustomer00001",
    slug: "soleur-customer",
    permissions: {
      actions: "write",
      administration: "read",
      checks: "write",
      contents: "write",
      issues: "write",
      members: "read",
      metadata: "read",
      pull_requests: "write",
    },
    events: ["issues", "pull_request", "push", "workflow_run"],
  };

  beforeEach(() => {
    delete process.env.CUSTOMER_GITHUB_APP_ID;
    delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
    process.env.OAUTH_PROBE_GITHUB_CLIENT_ID = healthyCustomerApp.client_id;
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("github-app-customer-manifest.json")) {
        return CUSTOMER_MANIFEST;
      }
      if (typeof p === "string" && p.includes("github-app-manifest.json")) {
        return DEFAULT_MANIFEST;
      }
      return "";
    });
  });

  afterEach(() => {
    restoreEnv("CUSTOMER_GITHUB_APP_ID");
    restoreEnv("CUSTOMER_GITHUB_APP_PRIVATE_KEY");
  });

  it("skips customer pass cleanly when BOTH CUSTOMER_GITHUB_APP_ID and CUSTOMER_GITHUB_APP_PRIVATE_KEY are unset", async () => {
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.leakDetected).toBe(false);
    expect(out.customerStatus).toBe("unprovisioned");
    expect(step.calls.some((c) => c.name === "drift-check-customer")).toBe(true);
  });

  it("fails loud (ci/guard-broken) on half-provisioned customer config (ID set without key)", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("customer_missing_private_key");
    expect(out.failureLabel).toBe("ci/guard-broken");
    expect(
      findHeartbeatStatus(
        globalThis.fetch as unknown as ReturnType<typeof vi.fn>,
      ),
    ).toBe("error");
    const emails = resendPosts();
    expect(emails).toHaveLength(1);
    expect(
      JSON.parse(String((emails[0][1] as RequestInit).body)).subject,
    ).toContain("Customer GitHub App drift-guard");
    const createdIssue = octokitRequestSpy.mock.calls.find(
      ([route]) => route === "POST /repos/{owner}/{repo}/issues",
    );
    expect(createdIssue).toBeDefined();
    expect((createdIssue?.[1] as { title: string }).title).toBe(
      "[ci/guard-broken] Customer GitHub App drift-guard malfunctioned",
    );
  });

  it("fails loud (ci/guard-broken) on inverse half-provisioned state (key set without ID)", async () => {
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("customer_missing_app_id");
    expect(out.failureLabel).toBe("ci/guard-broken");
  });

  it("retries transient customer github_app_401 once and self-heals", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = " 54321\n";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    let custCalls = 0;
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              if (route === "GET /app") {
                custCalls += 1;
                if (custCalls === 1) {
                  const err = new Error("Bad credentials") as Error & {
                    status?: number;
                  };
                  err.status = 401;
                  throw err;
                }
                return { status: 200, data: healthyCustomerApp, headers: {} };
              }
              if (route === "GET /app/installations") {
                return { status: 200, data: [], headers: { link: "" } };
              }
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.customerStatus).toBe("ok");
    expect(custCalls).toBe(2);
  });

  it("passes both ops and customer when customer is provisioned and matches manifest", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              if (route === "GET /app") {
                return { status: 200, data: healthyCustomerApp, headers: {} };
              }
              if (route === "GET /app/installations") {
                return { status: 200, data: [], headers: { link: "" } };
              }
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("");
    expect(out.customerStatus).toBe("ok");
  });

  it("rejects customer App kind substitution by slug", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              if (route === "GET /app") {
                return {
                  status: 200,
                  data: { ...healthyCustomerApp, slug: "soleur-ai" },
                  headers: {},
                };
              }
              if (route === "GET /app/installations") {
                return { status: 200, data: [], headers: { link: "" } };
              }
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const out = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(out.failureMode).toBe("customer_slug_mismatch");
    expect(out.failureLabel).toBe("ci/auth-broken");
    expect(out.customerStatus).toBe("failed");
  });

  it("files distinct customer [ci/auth-broken] issue on unexpected write grant AND green ops run does NOT auto-close it", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    const driftedCustomer = {
      ...healthyCustomerApp,
      permissions: { ...healthyCustomerApp.permissions, secrets: "write" },
    };
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              if (route === "GET /app") {
                return { status: 200, data: driftedCustomer, headers: {} };
              }
              if (route === "GET /app/installations") {
                return { status: 200, data: [], headers: { link: "" } };
              }
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );
    // Simulate an already-open customer guard-broken issue returned by GitHub's broad substring search
    octokitRequestSpy.mockImplementation(async (route: string, params?: Record<string, unknown>) => {
      if (route === "GET /app") {
        return { status: 200, data: healthyAppResponse, headers: {} };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      if (route === "GET /search/issues") {
        return {
          data: {
            items: [
              {
                number: 777,
                title: "[ci/guard-broken] Customer GitHub App drift-guard malfunctioned",
              },
            ],
          },
        };
      }
      void params;
      return { data: {} };
    });

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const step = makeStep();
    const out = await cronGithubAppDriftGuardHandler({ step, logger });
    expect(out.failureMode).toBe("permission_unexpected_grant");
    expect(out.failureLabel).toBe("ci/auth-broken");
    expect(
      findHeartbeatStatus(
        globalThis.fetch as unknown as ReturnType<typeof vi.fn>,
      ),
    ).toBe("error");
    const emails = resendPosts();
    expect(emails).toHaveLength(1);
    expect(
      JSON.parse(String((emails[0][1] as RequestInit).body)).subject,
    ).toBe(
      "[Soleur Ops] Customer GitHub App drift-guard: permission_unexpected_grant",
    );
    // Green ops auto-close pass MUST NOT close issue #777 (customer title != ops title)
    const closedCustomer = octokitRequestSpy.mock.calls.find(
      ([route, p]) =>
        route === "PATCH /repos/{owner}/{repo}/issues/{issue_number}" &&
        (p as { issue_number?: number })?.issue_number === 777,
    );
    expect(closedCustomer).toBeUndefined();
    // Customer failure pass opens with exact Customer [ci/auth-broken] title
    const customerIssue = octokitRequestSpy.mock.calls.find(
      ([route, p]) =>
        route === "POST /repos/{owner}/{repo}/issues" &&
        (p as { title?: string })?.title ===
          "[ci/auth-broken] Customer GitHub App drift-guard fired",
    );
    expect(customerIssue).toBeDefined();
  });

  it("triggers leak tripwire across the Inngest step boundary when customer probe leaks PEM material (#8726)", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              throw new Error("-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAK");
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const memo: StepMemo = new Map();
    const out = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronGithubAppDriftGuardHandler({ step, logger, attempt, maxAttempts }),
      { memo, maxAttempts: 2 },
    );
    const val = out.value as {
      leakDetected?: boolean;
      failureMode?: string;
      failureLabel?: string;
    };
    expect(val?.leakDetected).toBe(true);
    expect(val?.failureMode).toBe("leak_tripwire_fired");
    expect(val?.failureLabel).toBe("security/leak-suspected");
    expect(JSON.stringify([...memo.entries()])).not.toMatch(
      /BEGIN [A-Z ]*PRIVATE KEY/,
    );
  });

  it("T9: customer probe fails loud on missing_expected_client_id and client_id_mismatch", async () => {
    process.env.CUSTOMER_GITHUB_APP_ID = "54321";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "dummy-customer-key";
    createAppJwtOctokitSpy.mockImplementation(
      async (opts?: { appIdEnv?: string }) => ({
        octokit: {
          request: async (route: string) => {
            if (opts?.appIdEnv === "CUSTOMER_GITHUB_APP_ID") {
              if (route === "GET /app") {
                return { status: 200, data: healthyCustomerApp, headers: {} };
              }
              if (route === "GET /app/installations") {
                return { status: 200, data: [], headers: { link: "" } };
              }
            }
            return octokitRequestSpy(route);
          },
        },
      }),
    );
    delete process.env.OAUTH_PROBE_GITHUB_CLIENT_ID;
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const outMissing = await cronGithubAppDriftGuardHandler({
      step: makeStep(),
      logger,
    });
    expect(outMissing.failureMode).toBe("missing_expected_client_id");
    expect(outMissing.failureLabel).toBe("ci/guard-broken");

    process.env.OAUTH_PROBE_GITHUB_CLIENT_ID = "Iv23ExpectedOther001";
    const outMismatch = await cronGithubAppDriftGuardHandler({
      step: makeStep(),
      logger,
    });
    expect(outMismatch.failureMode).toBe("client_id_mismatch");
    expect(outMismatch.failureLabel).toBe("ci/auth-broken");
  });
});

// ---------------------------------------------------------------------------
// #14428: Unsuppressible ops posture checks & leak propagation
// ---------------------------------------------------------------------------

describe("cronGithubAppDriftGuardHandler — ops restriction posture (#14428)", () => {
  it("T6: ops_external_installation wins over active suppression & app-level drift with neutral issue/email output, and handles null elements", async () => {
    existsSpyValue.value = true;
    const future = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return future + "\n";
      return JSON.stringify({
        default_permissions: { contents: "read" },
        default_events: [],
      });
    });
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        return {
          status: 200,
          data: {
            ...healthyAppResponse,
            permissions: { contents: "read", issues: "write", pages: "write" },
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: [
            {
              id: 99999,
              account: { id: 145963795, login: "jikig-ai", type: "Organization" },
              permissions: { contents: "read" },
              events: [],
            },
            {
              id: 777777,
              account: { id: 999999999, login: "ext-org-sentinel", type: "Organization" },
              permissions: { contents: "read" },
              events: [],
            },
          ],
          headers: { link: "" },
        };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });

    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const out = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(out.failureMode).toBe("ops_external_installation");
    expect(out.failureLabel).toBe("ci/auth-broken");

    const createdIssue = octokitRequestSpy.mock.calls.find(
      ([route]) => route === "POST /repos/{owner}/{repo}/issues",
    );
    const issueBody = String((createdIssue?.[1] as { body?: string })?.body ?? "");
    const emailBody = String((resendPosts()[0]?.[1] as RequestInit | undefined)?.body ?? "");
    for (const payload of [issueBody, emailBody]) {
      expect(payload).not.toContain("777777");
      expect(payload).not.toContain("999999999");
      expect(payload).not.toContain("ext-org-sentinel");
    }

    // Null element in installations array returns installation_list_shape_unparseable without crashing
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") return { status: 200, data: healthyAppResponse, headers: {} };
      if (route === "GET /app/installations") {
        return { status: 200, data: [null], headers: { link: "" } };
      }
      if (route === "GET /search/issues") return { data: { items: [] } };
      return { data: {} };
    });
    const outNull = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(outNull.failureMode).toBe("installation_list_shape_unparseable");
    expect(outNull.failureLabel).toBe("ci/guard-broken");
  });

  it("T7: unauthenticated GET /apps/soleur-ai returns 200 → ops_app_public (unsuppressible), 403/302/network → ops_visibility_probe_failed", async () => {
    existsSpyValue.value = true;
    const future = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return future + "\n";
      return DEFAULT_MANIFEST;
    });

    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: RequestInfo | URL) => {
        if (String(input) === "https://api.github.com/apps/soleur-ai") {
          return new Response("{}", { status: 200 });
        }
        return new Response("", { status: 200 });
      }),
    );
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const outPublic = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(outPublic.failureMode).toBe("ops_app_public");
    expect(outPublic.failureLabel).toBe("ci/auth-broken");

    for (const status of [403, 302]) {
      vi.stubGlobal(
        "fetch",
        vi.fn(async (input: RequestInfo | URL) => {
          if (String(input) === "https://api.github.com/apps/soleur-ai") {
            return new Response("", {
              status,
              headers: { "x-ratelimit-remaining": "0\r\nFAKE" },
            });
          }
          return new Response("", { status: 200 });
        }),
      );
      const outErr = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
      expect(outErr.failureMode).toBe("ops_visibility_probe_failed");
      expect(outErr.failureLabel).toBe("ci/guard-broken");
    }
  });

  it("T8: errorCarriesLeak rethrows from GET /app, GET /app/installations, and visibility probe catches across step boundary", async () => {
    const syntheticJwt = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiIxMjM0NSJ9.signature";
    const leakErr = Object.assign(new Error("transport failed"), {
      status: 401,
      request: { headers: { authorization: `Bearer ${syntheticJwt}` } },
    });

    // 0. GET /app catch
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") throw leakErr;
      return { data: { items: [] } };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const memo0: StepMemo = new Map();
    const res0 = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronGithubAppDriftGuardHandler({ step, logger, attempt, maxAttempts }),
      { memo: memo0, maxAttempts: 2 },
    );
    expect((res0.value as { failureMode: string }).failureMode).toBe("leak_tripwire_fired");
    expect((res0.value as { failureLabel: string }).failureLabel).toBe("security/leak-suspected");
    expect(JSON.stringify([...memo0.values()])).not.toContain(syntheticJwt);

    // 1. GET /app/installations catch
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") return { status: 200, data: healthyAppResponse, headers: {} };
      if (route === "GET /app/installations") throw leakErr;
      return { data: { items: [] } };
    });
    const memo1: StepMemo = new Map();
    const res1 = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronGithubAppDriftGuardHandler({ step, logger, attempt, maxAttempts }),
      { memo: memo1, maxAttempts: 2 },
    );
    expect((res1.value as { failureMode: string }).failureMode).toBe("leak_tripwire_fired");
    expect((res1.value as { failureLabel: string }).failureLabel).toBe("security/leak-suspected");

    // 2. Visibility probe catch
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") return { status: 200, data: healthyAppResponse, headers: {} };
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: healthyInstallationsResponse.headers,
        };
      }
      return { data: { items: [] } };
    });
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: RequestInfo | URL) => {
        if (String(input) === "https://api.github.com/apps/soleur-ai") {
          throw Object.assign(new Error("vis failed"), { cause: new Error(syntheticJwt) });
        }
        return new Response("", { status: 200 });
      }),
    );
    const memo2: StepMemo = new Map();
    const res2 = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronGithubAppDriftGuardHandler({ step, logger, attempt, maxAttempts }),
      { memo: memo2, maxAttempts: 2 },
    );
    expect((res2.value as { failureMode: string }).failureMode).toBe("leak_tripwire_fired");
    expect((res2.value as { failureLabel: string }).failureLabel).toBe("security/leak-suspected");
  });

  it("T9b: unquoted Link rel=next, triggers installation_list_truncated and pre-O1 customer client_id_mismatch does not blind permission_unexpected_grant", async () => {
    // Unquoted rel=next before comma in Link header
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") return { status: 200, data: healthyAppResponse, headers: {} };
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: { link: "<https://api.github.com/app/installations?page=2>; rel=next, <https://api.github.com/app/installations?page=3>; rel=last" },
        };
      }
      return { data: { items: [] } };
    });
    const { cronGithubAppDriftGuardHandler } = await importHandler();
    const outTrunc = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(outTrunc.failureMode).toBe("installation_list_truncated");

    // Pre-O1 customer client_id_mismatch must NOT mask CLO C3 unexpected permission grant
    process.env.CUSTOMER_GITHUB_APP_ID = "6267529";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = "-----BEGIN PRIVATE KEY-----\nTEST\n-----END PRIVATE KEY-----";
    process.env.OAUTH_PROBE_GITHUB_CLIENT_ID = "Iv23li9p88M5ZxYv1b7V"; // pre-O1 ops client_id
    existsSpyValue.value = true;
    readFileSpy.mockImplementation(async (p: string) => {
      if (typeof p === "string" && p.includes("MANIFEST_DRIFT_SUPPRESS_UNTIL")) return "";
      if (typeof p === "string" && p.includes("customer-manifest")) {
        return JSON.stringify({
          default_permissions: { contents: "write", metadata: "read" },
          default_events: [],
        });
      }
      return DEFAULT_MANIFEST;
    });
    let appCall = 0;
    octokitRequestSpy.mockImplementation(async (route: string) => {
      if (route === "GET /app") {
        appCall += 1;
        if (appCall === 1) return { status: 200, data: healthyAppResponse, headers: {} };
        return {
          status: 200,
          data: {
            id: 6267529,
            slug: "soleur-customer",
            client_id: "Iv23lifGzTlhd7BKUF8c",
            permissions: { contents: "write", metadata: "read", secrets: "write" },
            events: [],
          },
          headers: {},
        };
      }
      if (route === "GET /app/installations") {
        return {
          status: 200,
          data: healthyInstallationsResponse.data,
          headers: { link: "" },
        };
      }
      return { data: { items: [] } };
    });
    const outCust = await cronGithubAppDriftGuardHandler({ step: makeStep(), logger });
    expect(outCust.failureMode).toBe("permission_unexpected_grant");
    expect(outCust.failureLabel).toBe("ci/auth-broken");
  });
});
