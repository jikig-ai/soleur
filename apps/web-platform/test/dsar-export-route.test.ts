import { describe, it, expect, beforeEach, vi } from "vitest";

// Route tests for app/api/account/export/* — Phase 6.
//
// Per plan rev-2 FR3 + FR5 + AC4 + AC5 + AC16 + AC20 + AC24.
//
// Each test mocks the supabase client surface the route consumes so
// we exercise the route's branching (CSRF, auth, rate-limit, reauth,
// lifecycle gates) without a live Supabase. Cross-tenant correctness
// is covered separately by dsar-export-cross-tenant.integration.test.ts
// (Phase 10).

const hoisted = vi.hoisted(() => ({
  getUserMock: vi.fn(),
  getSessionMock: vi.fn(),
  signInWithPasswordMock: vi.fn(),
  fromMock: vi.fn(),
  rpcMock: vi.fn(),
  storageMock: vi.fn(),
  enqueueExportMock: vi.fn(),
  issueDsarExportProofMock: vi.fn(),
  getActiveSessionIdMock: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(async () => ({
    auth: {
      getUser: hoisted.getUserMock,
      getSession: hoisted.getSessionMock,
      signInWithPassword: hoisted.signInWithPasswordMock,
    },
    from: hoisted.fromMock,
  })),
  // createServiceClient is re-exported from server; tests stub the
  // service path below.
  createServiceClient: vi.fn(() => ({
    from: hoisted.fromMock,
    rpc: hoisted.rpcMock,
    storage: hoisted.storageMock(),
  })),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: vi.fn(() => ({
    from: hoisted.fromMock,
    rpc: hoisted.rpcMock,
    storage: hoisted.storageMock(),
  })),
  serverUrl: () => "https://test.supabase.co",
}));

vi.mock("@/server/dsar-export", () => ({
  enqueueExport: hoisted.enqueueExportMock,
  issueDsarExportProof: hoisted.issueDsarExportProofMock,
}));

vi.mock("@/server/dsar-reauth", async () => {
  const actual = await vi.importActual<typeof import("../server/dsar-reauth")>(
    "../server/dsar-reauth",
  );
  return {
    ...actual,
    getActiveSessionId: hoisted.getActiveSessionIdMock,
  };
});

vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import { POST as postExport } from "../app/api/account/export/route";
import { POST as postReauth } from "../app/(dashboard)/dashboard/settings/privacy/reauth/route";
import { POST as postReissue } from "../app/api/account/export/[jobId]/route";
import { GET as getDownload } from "../app/api/account/export/[jobId]/download/route";

const USER_ID = "11111111-1111-1111-1111-111111111111";
const SESSION_ID = "22222222-2222-2222-2222-222222222222";
const JOB_ID = "33333333-3333-3333-3333-333333333333";

function makeRequest(
  method: "POST" | "GET",
  path: string,
  init: { headers?: Record<string, string>; body?: unknown } = {},
): Request {
  const url = `https://app.soleur.ai${path}`;
  return new Request(url, {
    method,
    headers: {
      origin: "https://app.soleur.ai",
      ...(init.headers ?? {}),
    },
    body: init.body ? JSON.stringify(init.body) : undefined,
  });
}

beforeEach(() => {
  vi.clearAllMocks();
  hoisted.storageMock.mockReturnValue({
    from: () => ({
      remove: vi.fn().mockResolvedValue({ data: null, error: null }),
    }),
  });
});

describe("POST privacy reauth — durable proof issuance", () => {
  const proofId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const oauthAuthTime = 1_768_000_000;

  function authenticateOAuth(sub: string) {
    hoisted.getUserMock.mockResolvedValue({ data: { user: { id: USER_ID, email: "tester@example.com" } } });
    const claims = Buffer.from(JSON.stringify({ sub, session_id: SESSION_ID, auth_time: oauthAuthTime })).toString("base64url");
    hoisted.getSessionMock.mockResolvedValue({ data: { session: { access_token: `synthetic.${claims}.fixture` } } });
  }

  it("returns the database-issued proof bound to the verified subject and session", async () => {
    authenticateOAuth(USER_ID);
    hoisted.issueDsarExportProofMock.mockResolvedValue(proofId);
    const response = await postReauth(makeRequest("POST", "/dashboard/settings/privacy/reauth", { body: { mode: "oauth_completed" } }));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ event_id: proofId });
    expect(hoisted.issueDsarExportProofMock).toHaveBeenCalledWith(USER_ID, SESSION_ID, oauthAuthTime);
  });

  it("refuses to issue a proof for session claims belonging to a different user", async () => {
    authenticateOAuth("00000000-0000-4000-8000-000000000004");
    const response = await postReauth(makeRequest("POST", "/dashboard/settings/privacy/reauth", { body: { mode: "oauth_completed" } }));
    expect(response.status).toBe(401);
    expect(hoisted.issueDsarExportProofMock).not.toHaveBeenCalled();
  });

  it("binds password proof to the session written by password sign-in", async () => {
    authenticateOAuth(USER_ID);
    const newSession = "00000000-0000-4000-8000-000000000005";
    const claims = Buffer.from(JSON.stringify({ sub: USER_ID, session_id: newSession })).toString("base64url");
    hoisted.signInWithPasswordMock.mockResolvedValue({
      data: { session: { access_token: `synthetic.${claims}.fixture` } },
      error: null,
    });
    hoisted.issueDsarExportProofMock.mockResolvedValue(proofId);
    const response = await postReauth(makeRequest("POST", "/dashboard/settings/privacy/reauth", {
      body: { mode: "password", password: "synthetic-fixture" },
    }));
    expect(response.status).toBe(200);
    expect(hoisted.issueDsarExportProofMock).toHaveBeenCalledWith(USER_ID, newSession, undefined);
  });
});

describe("POST /api/account/export — verified admission", () => {
  const REQUEST_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const RECEIPT = { jobId: JOB_ID, acknowledgedAt: "2026-05-12T10:00:00Z" };

  function authenticate() {
    hoisted.getUserMock.mockResolvedValue({ data: { user: { id: USER_ID } }, error: null });
    hoisted.getActiveSessionIdMock.mockResolvedValue({ userId: USER_ID, sessionId: SESSION_ID });
  }

  it("rejects mismatched Origin with 403", async () => {
    const request = makeRequest("POST", "/api/account/export", { headers: { origin: "https://evil.example" } });
    expect((await postExport(request)).status).toBe(403);
    expect(hoisted.enqueueExportMock).not.toHaveBeenCalled();
  });

  it("rejects missing authentication before admission", async () => {
    const { ReauthEventInvalid } = await import("../server/dsar-reauth");
    hoisted.getUserMock.mockResolvedValue({ data: null, error: null });
    hoisted.getActiveSessionIdMock.mockRejectedValue(new ReauthEventInvalid("not_found"));
    const request = makeRequest("POST", "/api/account/export", { headers: { "x-reauth-event": REQUEST_ID } });
    expect((await postExport(request)).status).toBe(401);
    expect(hoisted.enqueueExportMock).not.toHaveBeenCalled();
  });

  it("rejects a missing or invalid proof before admission", async () => {
    authenticate();
    for (const headers of [{}, { "x-reauth-event": "invalid" }] as Record<string, string>[]) {
      const response = await postExport(makeRequest("POST", "/api/account/export", { headers }));
      expect(response.status).toBe(401);
      expect(await response.json()).toMatchObject({ reason: "not_found" });
    }
    expect(hoisted.enqueueExportMock).not.toHaveBeenCalled();
  });

  it("maps a mismatched proof from the admission boundary to 403", async () => {
    authenticate();
    const { ReauthEventInvalid } = await import("../server/dsar-reauth");
    hoisted.enqueueExportMock.mockRejectedValue(new ReauthEventInvalid("session_mismatch"));
    const request = makeRequest("POST", "/api/account/export", { headers: { "x-reauth-event": REQUEST_ID } });
    expect((await postExport(request)).status).toBe(403);
    expect(hoisted.enqueueExportMock).toHaveBeenCalledOnce();
  });

  it("maps the fresh-request abuse limit from admission to 429", async () => {
    authenticate();
    const { DsarAdmissionRateLimited } = await import("../server/dsar-reauth");
    hoisted.enqueueExportMock.mockRejectedValue(new DsarAdmissionRateLimited());
    const request = makeRequest("POST", "/api/account/export", { headers: { "x-reauth-event": REQUEST_ID } });
    expect((await postExport(request)).status).toBe(429);
    expect(hoisted.enqueueExportMock).toHaveBeenCalledOnce();
  });

  it("returns the original 202 receipt on an authenticated retry within 60 seconds", async () => {
    authenticate();
    hoisted.enqueueExportMock.mockResolvedValue(RECEIPT);
    const header = makeRequest("POST", "/api/account/export", { headers: { "x-reauth-event": REQUEST_ID } });
    const body = makeRequest("POST", "/api/account/export", { body: { reauth_event_id: REQUEST_ID } });
    for (const request of [header, body]) {
      const response = await postExport(request);
      expect(response.status).toBe(202);
      expect(await response.json()).toEqual({ job_id: JOB_ID, acknowledged_at: RECEIPT.acknowledgedAt });
    }
    expect(hoisted.enqueueExportMock).toHaveBeenCalledTimes(2);
    expect(hoisted.enqueueExportMock).toHaveBeenLastCalledWith(expect.objectContaining({
      userId: USER_ID, workspaceId: USER_ID, sessionId: SESSION_ID, reauthEventId: REQUEST_ID,
    }));
  });
});

describe("GET /api/account/export/[jobId]/download — lifecycle gates", () => {
  function setUserAndSession() {
    hoisted.getUserMock.mockResolvedValue({
      data: { user: { id: USER_ID } },
      error: null,
    });
    hoisted.getSessionMock.mockResolvedValue({
      data: { session: { session_id: SESSION_ID } },
    });
    hoisted.getActiveSessionIdMock.mockResolvedValue({
      userId: USER_ID,
      sessionId: SESSION_ID,
    });
  }

  async function setUserAndUnknownSession() {
    hoisted.getUserMock.mockResolvedValue({ data: null, error: null });
    const actual = await vi.importActual<typeof import("../server/dsar-reauth")>(
      "../server/dsar-reauth",
    );
    hoisted.getActiveSessionIdMock.mockRejectedValue(
      new actual.ReauthEventInvalid("not_found"),
    );
  }

  function mockFromJob(jobRow: Record<string, unknown> | null) {
    hoisted.fromMock.mockImplementation((tableName: string) => {
      if (tableName === "dsar_export_jobs") {
        const row = jobRow && { notice_snapshot_required: false, ...jobRow };
        const filters: Array<[string, unknown]> = [];
        const chain = {
          select: () => chain,
          update: () => chain,
          eq: (column: string, value: unknown) => {
            filters.push([column, value]);
            return chain;
          },
          maybeSingle: async () => ({
            data: row && filters.every(([column, value]) => row[column as keyof typeof row] === value)
              ? row : null,
            error: null,
          }),
        };
        return chain;
      }
      if (tableName === "dsar_export_audit_pii") {
        return {
          select: () => ({
            eq: () => ({
              eq: () => ({
                order: () => ({
                  limit: async () => ({ data: [], error: null }),
                }),
              }),
            }),
          }),
        };
      }
      throw new Error(`Unexpected from(${tableName})`);
    });
  }

  it("keeps the legacy download path away from a completed snapshot job", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "completed",
      owner_session_id: SESSION_ID,
      signed_url_expires_at: new Date(Date.now() + 60_000).toISOString(),
      notice_snapshot_required: true,
    });
    const fetchMock = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response("synthetic legacy archive"));
    try {
      const res = await getDownload(
        makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
        { params: Promise.resolve({ jobId: JOB_ID }) },
      );
      expect(res.status).toBe(410);
      expect(hoisted.fromMock).toHaveBeenCalledExactlyOnceWith("dsar_export_jobs");
      expect(fetchMock).not.toHaveBeenCalled();
    } finally {
      fetchMock.mockRestore();
    }
  });

  it("keeps the legacy reissue path away from a completed snapshot job", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "completed",
      signed_url_expires_at: new Date(Date.now() + 60_000).toISOString(),
      notice_snapshot_required: true,
    });
    const res = await postReissue(
      makeRequest("POST", `/api/account/export/${JOB_ID}`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(404);
    expect(hoisted.fromMock).toHaveBeenCalledExactlyOnceWith("dsar_export_jobs");
    expect(hoisted.rpcMock).not.toHaveBeenCalled();
  });

  it("keeps completed legacy bundle download and reissue available", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "completed",
      owner_session_id: SESSION_ID,
      signed_url_expires_at: new Date(Date.now() + 60_000).toISOString(),
    });
    const fetchMock = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response("synthetic legacy archive"));
    try {
      const reissued = await postReissue(
        makeRequest("POST", `/api/account/export/${JOB_ID}`),
        { params: Promise.resolve({ jobId: JOB_ID }) },
      );
      expect(reissued.status).toBe(200);
      const downloaded = await getDownload(
        makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
        { params: Promise.resolve({ jobId: JOB_ID }) },
      );
      expect(downloaded.status).toBe(200);
      expect(await downloaded.text()).toBe("synthetic legacy archive");
      expect(fetchMock).toHaveBeenCalledTimes(1);
    } finally {
      fetchMock.mockRestore();
    }
  });

  it("returns 401 when unauthenticated (no session_id claim)", async () => {
    await setUserAndUnknownSession();
    const res = await getDownload(
      makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(401);
  });

  it("returns 410 Gone for non-existent job (unknown jobId)", async () => {
    setUserAndSession();
    mockFromJob(null);
    const res = await getDownload(
      makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(410);
    const body = await res.json();
    expect(body.error).toBe("export_expired");
  });

  it("returns 410 Gone when job status is `expired`", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "expired",
      owner_session_id: SESSION_ID,
      signed_url_expires_at: new Date(Date.now() + 60_000).toISOString(),
    });
    const res = await getDownload(
      makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(410);
  });

  it("returns 410 Gone when signed_url_expires_at is in the past", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "completed",
      owner_session_id: SESSION_ID,
      signed_url_expires_at: new Date(Date.now() - 1000).toISOString(),
    });
    const res = await getDownload(
      makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(410);
  });

  it("returns 409 session_mismatch when owner_session_id differs", async () => {
    setUserAndSession();
    mockFromJob({
      id: JOB_ID,
      user_id: USER_ID,
      status: "completed",
      owner_session_id: "other-session",
      signed_url_expires_at: new Date(Date.now() + 60_000).toISOString(),
    });
    const res = await getDownload(
      makeRequest("GET", `/api/account/export/${JOB_ID}/download`),
      { params: Promise.resolve({ jobId: JOB_ID }) },
    );
    expect(res.status).toBe(409);
    const body = await res.json();
    expect(body.error).toBe("session_mismatch");
  });
});
