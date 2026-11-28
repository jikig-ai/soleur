import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";

const { getUser, getSession } = vi.hoisted(() => ({ getUser: vi.fn(), getSession: vi.fn() }));
vi.mock("../server/request-auth", () => ({
  boundedAuthGetUser: getUser,
  boundedAuthGetSession: getSession,
}));

import { getActiveSessionId } from "../server/dsar-reauth";

const client = {} as SupabaseClient;
const userId = "00000000-0000-4000-8000-000000000001";
const sessionId = "00000000-0000-4000-8000-000000000002";

function authenticatedWith(claims: Record<string, string | undefined>) {
  const token = Buffer.from(JSON.stringify(claims)).toString("base64url");
  getUser.mockResolvedValue({ user: { id: userId } });
  getSession.mockResolvedValue({ session: { access_token: `synthetic.${token}.fixture` } });
}

describe("DSAR authenticated session binding", () => {
  it.each(["session_id", "ses_id"])("binds the verified subject to %s", async (claim) => {
    authenticatedWith({ sub: userId, [claim]: sessionId });
    await expect(getActiveSessionId(client)).resolves.toEqual({ userId, sessionId });
  });

  it.each([
    { sub: userId },
    { sub: userId, session_id: "conversation" },
    { sub: "00000000-0000-4000-8000-000000000003", session_id: sessionId },
  ])("refuses missing, malformed or mismatched session claims", async (claims) => {
    authenticatedWith(claims);
    await expect(getActiveSessionId(client)).rejects.toMatchObject({ reason: "not_found" });
  });

  it("refuses a session when the subject cannot be verified", async () => {
    authenticatedWith({ sub: userId, session_id: sessionId });
    getUser.mockResolvedValue(null);
    await expect(getActiveSessionId(client)).rejects.toMatchObject({ reason: "not_found" });
  });
});
