import type { SupabaseClient } from "@supabase/supabase-js";
import { isUuid } from "@/lib/is-uuid";
import { boundedAuthGetSession, boundedAuthGetUser } from "@/server/request-auth";

export class ReauthEventInvalid extends Error {
  readonly name = "ReauthEventInvalid";

  constructor(readonly reason: "not_found" | "expired" | "session_mismatch") {
    super(`reauth event invalid: ${reason}`);
  }
}

export class DsarAdmissionRateLimited extends Error {
  readonly name = "DsarAdmissionRateLimited";

  constructor() {
    super("DSAR admission rate limited");
  }
}

/** Pair the verified Supabase subject with its session claim. */
export async function getActiveSessionId(
  supabase: SupabaseClient,
): Promise<{ userId: string; sessionId: string }> {
  const userData = await boundedAuthGetUser(supabase);
  if (!userData?.user) throw new ReauthEventInvalid("not_found");

  const sessionData = await boundedAuthGetSession(supabase);
  const claims = readDsarSessionClaims(sessionData?.session?.access_token);
  const sessionId = claims?.session_id ?? claims?.ses_id;
  if (claims?.sub !== userData.user.id || !isUuid(sessionId)) {
    throw new ReauthEventInvalid("not_found");
  }
  return { userId: userData.user.id, sessionId };
}

interface SessionClaims {
  sub?: unknown;
  session_id?: unknown;
  ses_id?: unknown;
  auth_time?: unknown;
}

/** Decode claims from a token obtained through the authenticated Supabase client. */
export function readDsarSessionClaims(jwt: string | undefined): SessionClaims | null {
  const payload = jwt?.split(".")[1];
  if (!payload) return null;
  try {
    return JSON.parse(Buffer.from(payload, "base64url").toString("utf8")) as SessionClaims;
  } catch {
    return null;
  }
}
