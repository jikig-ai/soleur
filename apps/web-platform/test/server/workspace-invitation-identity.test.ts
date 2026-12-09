import { describe, it, expect, vi, beforeEach } from "vitest";

const {
  mockGetUser,
  mockUserRpc,
  mockServiceFrom,
  mockServiceRpc,
  mockValidateOrigin,
  mockAcceptInvitation,
  mockDeclineInvitation,
  mockSendEmail,
} = vi.hoisted(() => ({
  mockGetUser: vi.fn(),
  mockUserRpc: vi.fn(),
  mockServiceFrom: vi.fn(),
  mockServiceRpc: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockAcceptInvitation: vi.fn(),
  mockDeclineInvitation: vi.fn(),
  mockSendEmail: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(() => ({
    auth: { getUser: mockGetUser },
    // ADR-044 (#4543): the accept route switches the member's active workspace
    // via the membership-checked set_current_workspace_id RPC on the USER client.
    rpc: mockUserRpc,
  })),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: vi.fn(() => ({
    from: mockServiceFrom,
    rpc: mockServiceRpc,
  })),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: mockValidateOrigin,
  rejectCsrf: vi.fn(),
}));

// The routes' identity check is the real `isIntendedInvitee` (one helper shared
// by accept, decline and the invite page) and the real `readInvitationForIdentity`
// (one read for both routes); only the RPC wrappers are stubbed.
vi.mock("@/server/workspace-invitations", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace-invitations")>();
  return {
    isIntendedInvitee: actual.isIntendedInvitee,
    readInvitationForIdentity: actual.readInvitationForIdentity,
    acceptWorkspaceInvitation: mockAcceptInvitation,
    declineWorkspaceInvitation: mockDeclineInvitation,
  };
});

vi.mock("@/server/notifications", () => ({
  sendInviteAcceptedEmail: mockSendEmail,
}));

const { mockReportSilentFallback } = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

import {
  isIntendedInvitee,
  readInvitationForIdentity,
} from "@/server/workspace-invitations";

function makeRequest(body: Record<string, unknown>): Request {
  return new Request("http://localhost:3000/api/workspace/accept-invite", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

function chainableMock(data: unknown, error: { code?: string; message: string } | null = null) {
  const chain: Record<string, unknown> = {};
  const methods = ["select", "eq", "neq", "in", "is", "gt", "gte", "lt", "lte", "order", "limit"];
  for (const m of methods) {
    chain[m] = vi.fn(() => chain);
  }
  chain.single = vi.fn(() => ({
    then: (fn?: (v: unknown) => unknown) =>
      Promise.resolve({ data, error }).then(fn),
  }));
  chain.then = (fn?: (v: unknown) => unknown) =>
    Promise.resolve({ data, error: null }).then(fn);
  return chain;
}

const INVITATION_ID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
const INVITEE_USER_ID = "11111111-2222-3333-4444-555555555555";
const INVITEE_EMAIL = "alice@example.com";
const ATTACKER_USER_ID = "99999999-8888-7777-6666-555555555555";
const ATTACKER_EMAIL = "mallory@evil.com";

const INVITATION_ROW = {
  inviter_user_id: "00000000-0000-0000-0000-000000000001",
  invitee_user_id: INVITEE_USER_ID,
  invitee_email: INVITEE_EMAIL,
  workspace_id: "ws-001",
  workspaces: [{ name: "Team Alpha" }],
};

const INVITATION_ROW_EMAIL_ONLY = {
  ...INVITATION_ROW,
  invitee_user_id: null,
};

const ANONYMISED_ROW = { ...INVITATION_ROW, invitee_user_id: null, invitee_email: null };

beforeEach(() => {
  vi.clearAllMocks();
  mockValidateOrigin.mockReturnValue({ valid: true, origin: "http://localhost:3000" });
  mockSendEmail.mockResolvedValue(undefined);
  mockUserRpc.mockResolvedValue({ data: null, error: null });
});

describe("accept-invite identity check", () => {
  let acceptPOST: (req: Request) => Promise<Response>;

  beforeEach(async () => {
    const mod = await import(
      "@/app/api/workspace/accept-invite/route"
    );
    acceptPOST = mod.POST;
  });

  it("returns 403 when authenticated user does not match invitee_user_id", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);

    const body = await res.json();
    expect(body.error).toBe("not_intended_invitee");
  });

  it("returns 403 when authenticated user email does not match invitee_email (invitee_user_id null)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW_EMAIL_ONLY));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);

    const body = await res.json();
    expect(body.error).toBe("not_intended_invitee");
  });

  it("proceeds to RPC when authenticated user matches invitee_user_id", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: INVITEE_USER_ID, email: INVITEE_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });
    mockSendEmail.mockResolvedValue(undefined);

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(200);
    expect(mockAcceptInvitation).toHaveBeenCalledWith(INVITATION_ID, INVITEE_USER_ID);
  });

  it("switches the member's ACTIVE workspace to the accepted workspace (set_current_workspace_id) so they land in the shared workspace, not a 404 (#4543)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: INVITEE_USER_ID, email: INVITEE_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(200);
    expect(mockUserRpc).toHaveBeenCalledWith("set_current_workspace_id", {
      p_workspace_id: "ws-001",
    });
  });

  it("still returns 200 when the active-workspace switch fails (accept already committed; switch is best-effort)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: INVITEE_USER_ID, email: INVITEE_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });
    mockUserRpc.mockResolvedValue({ data: null, error: { message: "boom" } });

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(200);
  });

  it("proceeds to RPC when authenticated user email matches invitee_email (case-insensitive)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: "different-id", email: "Alice@Example.COM" } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW_EMAIL_ONLY));
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });
    mockSendEmail.mockResolvedValue(undefined);

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(200);
    expect(mockAcceptInvitation).toHaveBeenCalled();
  });

  it("returns RPC error status when not_intended_invitee comes from RPC (403)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: INVITEE_USER_ID, email: INVITEE_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockAcceptInvitation.mockResolvedValue({ ok: false, reason: "not_intended_invitee" });

    const res = await acceptPOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);
  });
});

describe("decline-invite identity check", () => {
  let declinePOST: (req: Request) => Promise<Response>;

  beforeEach(async () => {
    const mod = await import(
      "@/app/api/workspace/decline-invite/route"
    );
    declinePOST = mod.POST;
  });

  it("returns 403 when authenticated user does not match invitee_user_id", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockDeclineInvitation.mockResolvedValue({ ok: true });

    const res = await declinePOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);

    const body = await res.json();
    expect(body.error).toBe("not_intended_invitee");
  });

  it("returns 403 when authenticated user email does not match invitee_email (invitee_user_id null)", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW_EMAIL_ONLY));
    mockDeclineInvitation.mockResolvedValue({ ok: true });

    const res = await declinePOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);

    const body = await res.json();
    expect(body.error).toBe("not_intended_invitee");
  });

  it("proceeds to RPC when authenticated user matches invitee_user_id", async () => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: INVITEE_USER_ID, email: INVITEE_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(INVITATION_ROW));
    mockDeclineInvitation.mockResolvedValue({ ok: true });

    const res = await declinePOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(200);
    expect(mockDeclineInvitation).toHaveBeenCalledWith(INVITATION_ID, INVITEE_USER_ID);
  });

  // R8-7: the caller's email is looked up only when the email leg can decide
  // the check (no invitee_user_id, and an invitee_email to compare against).
  // With no request header, verifiedUserId costs one getUser; the session
  // mock has no getSession, so an email lookup costs a second one.
  it.each([
    ["the invitation names a user id", INVITATION_ROW, 1],
    ["the invitation's email was removed (anonymised)", ANONYMISED_ROW, 1],
    ["the invitation is addressed by email only", INVITATION_ROW_EMAIL_ONLY, 2],
  ] as const)("looks up the caller's email only when needed: %s", async (_label, row, getUserCalls) => {
    mockGetUser.mockResolvedValue({
      data: { user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL } },
    });
    mockServiceFrom.mockReturnValue(chainableMock(row));

    const res = await declinePOST(makeRequest({ invitationId: INVITATION_ID }));
    expect(res.status).toBe(403);
    expect(mockGetUser).toHaveBeenCalledTimes(getUserCalls);
  });
});

// R7-4: one table drives BOTH routes, so a read-failure skip, a missing-row
// fall-through or an anonymised-row match cannot come back on one route only.
// The identity check is the only one that holds for an anonymised invitation
// (the RPC's own `LOWER(NULL) <> ...` is NULL, not true), so it is never
// skipped: a failed read is 503 (mirrored to Sentry), a missing row 404, and
// the RPC is reached in neither case.
const ROUTES = [
  {
    name: "accept-invite",
    path: "@/app/api/workspace/accept-invite/route",
    op: "accept.read-invitation",
    rpc: mockAcceptInvitation,
  },
  {
    name: "decline-invite",
    path: "@/app/api/workspace/decline-invite/route",
    op: "decline.read-invitation",
    rpc: mockDeclineInvitation,
  },
] as const;


interface Row {
  label: string;
  user: { id: string; email?: string };
  body: Record<string, unknown>;
  read: { data: unknown; error: { code?: string; message: string } | null };
  status: number;
  error: string;
  /** true: reportSilentFallback called with the route's read op; false: not called. */
  reported: boolean;
}

const SHARED_ROWS: Row[] = [
  {
    label: "a failed invitation read refuses with 503 and is mirrored to Sentry",
    user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL },
    body: { invitationId: INVITATION_ID },
    read: { data: null, error: { code: "57014", message: "statement timeout" } },
    status: 503,
    error: "invitation_read_failed",
    reported: true,
  },
  {
    label: "a missing row (PGRST116) is 404 and is not reported",
    user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL },
    body: { invitationId: INVITATION_ID },
    read: { data: null, error: { code: "PGRST116", message: "no rows" } },
    status: 404,
    error: "invitation_not_found",
    reported: false,
  },
  // Was decline's "falls through to RPC when invitation not found (invRow null)":
  // an empty read no longer reaches the RPC on either route.
  {
    label: "an empty read (no row, no error) is 404 and never reaches the RPC",
    user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL },
    body: { invitationId: INVITATION_ID },
    read: { data: null, error: null },
    status: 404,
    error: "invitation_not_found",
    reported: false,
  },
  {
    label: "a non-UUID invitationId is 400 invalid_body before any read",
    user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL },
    body: { invitationId: "'; select pg_sleep(10); --" },
    read: { data: null, error: { code: "22P02", message: "invalid input syntax for type uuid" } },
    status: 400,
    error: "invalid_body",
    reported: false,
  },
  // R6-1: for an account with no email, `undefined === undefined` used to match
  // an anonymised row (both invitee fields NULL).
  {
    label: "an anonymised invitation (both invitee fields NULL) is 403 for an account with no email",
    user: { id: ATTACKER_USER_ID },
    body: { invitationId: INVITATION_ID },
    read: { data: ANONYMISED_ROW, error: null },
    status: 403,
    error: "not_intended_invitee",
    reported: false,
  },
  // Control: an account WITH an email never matched a NULL invitee_email, before
  // or after R6-1; this row pins that the no-email row above is the one under test.
  {
    label: "control: an anonymised invitation is 403 for an account with an email",
    user: { id: ATTACKER_USER_ID, email: ATTACKER_EMAIL },
    body: { invitationId: INVITATION_ID },
    read: { data: ANONYMISED_ROW, error: null },
    status: 403,
    error: "not_intended_invitee",
    reported: false,
  },
];

describe.each(ROUTES)("$name — shared identity table", (route) => {
  let POST: (req: Request) => Promise<Response>;

  beforeEach(async () => {
    POST = (await import(route.path)).POST;
    mockAcceptInvitation.mockResolvedValue({ ok: true, workspaceId: "ws-001", attestationId: "att-1" });
    mockDeclineInvitation.mockResolvedValue({ ok: true });
  });

  it.each(SHARED_ROWS)("$label", async (row) => {
    mockGetUser.mockResolvedValue({ data: { user: row.user } });
    mockServiceFrom.mockReturnValue(chainableMock(row.read.data, row.read.error));

    const res = await POST(makeRequest(row.body));
    expect(res.status).toBe(row.status);
    expect((await res.json()).error).toBe(row.error);
    expect(route.rpc).not.toHaveBeenCalled();

    if (row.reported) {
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({ feature: "workspace-invitations", op: route.op }),
      );
    } else {
      expect(mockReportSilentFallback).not.toHaveBeenCalled();
    }
    if (row.error === "invalid_body") {
      // Rejected before the read: caller text never reaches the database or Sentry.
      expect(mockServiceFrom).not.toHaveBeenCalled();
    }
  });
});

// R8-7: the one read both routes make before the identity check.
describe("readInvitationForIdentity", () => {
  async function read(data: unknown, error: { code?: string; message: string } | null) {
    const chain = chainableMock(data, error);
    const service = { from: vi.fn(() => chain) };
    const result = await readInvitationForIdentity(
      service as never,
      INVITATION_ID,
      "invitee_user_id, invitee_email",
      "decline.read-invitation",
    );
    return { result, service, chain };
  }

  it("reads the named columns of the one invitation", async () => {
    const { result, service, chain } = await read(INVITATION_ROW, null);
    expect(result).toEqual({ ok: true, row: INVITATION_ROW });
    expect(service.from).toHaveBeenCalledWith("workspace_invitations");
    expect(chain.select).toHaveBeenCalledWith("invitee_user_id, invitee_email");
    expect(chain.eq).toHaveBeenCalledWith("id", INVITATION_ID);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it.each([
    ["PGRST116 (no rows)", { code: "PGRST116", message: "no rows" }],
    ["an empty read", null],
  ])("%s is 404 invitation_not_found, not reported", async (_label, error) => {
    const { result } = await read(null, error);
    expect(result).toEqual({ ok: false, status: 404, error: "invitation_not_found" });
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("any other error is 503 invitation_read_failed, reported under the caller's op", async () => {
    const { result } = await read(null, { code: "57014", message: "statement timeout" });
    expect(result).toEqual({ ok: false, status: 503, error: "invitation_read_failed" });
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      { code: "57014", message: "statement timeout" },
      expect.objectContaining({ feature: "workspace-invitations", op: "decline.read-invitation" }),
    );
  });
});

describe("isIntendedInvitee", () => {
  it.each([
    ["user id match", { invitee_user_id: INVITEE_USER_ID, invitee_email: INVITEE_EMAIL }, INVITEE_USER_ID, null, true],
    ["user id mismatch, email ignored when a user id is set", { invitee_user_id: INVITEE_USER_ID, invitee_email: INVITEE_EMAIL }, ATTACKER_USER_ID, INVITEE_EMAIL, false],
    ["email match, case-insensitive", { invitee_user_id: null, invitee_email: INVITEE_EMAIL }, ATTACKER_USER_ID, "Alice@Example.COM", true],
    ["email mismatch", { invitee_user_id: null, invitee_email: INVITEE_EMAIL }, ATTACKER_USER_ID, ATTACKER_EMAIL, false],
    ["anonymised row, caller has no email", { invitee_user_id: null, invitee_email: null }, ATTACKER_USER_ID, null, false],
    ["anonymised row, caller has an email", { invitee_user_id: null, invitee_email: null }, ATTACKER_USER_ID, ATTACKER_EMAIL, false],
    ["signed out (no user id, no email)", { invitee_user_id: null, invitee_email: INVITEE_EMAIL }, null, null, false],
    ["no user id on the row (the invite page's lookup), email match", { invitee_email: INVITEE_EMAIL }, INVITEE_USER_ID, INVITEE_EMAIL, true],
  ] as const)("%s", (_label, row, userId, email, expected) => {
    expect(isIntendedInvitee(row, userId, email)).toBe(expected);
  });
});
