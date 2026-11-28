// POST /dashboard/settings/privacy/reauth
//
// Phase 7 of feat-dsar-art15-export-endpoint (#3637, plan rev-2).
// FR2 + AC3 + AC27 + RK4.
//
// Two modes:
//
//   mode: "password"
//     - Body: { password: string }
//     - Re-verifies the active user's password via
//       supabase.auth.signInWithPassword(email, password). Email is
//       sourced from boundedAuthGetUser() so the client cannot
//       supply an arbitrary identity.
//     - On success: issue a reauth event with no authTime (password
//       path doesn't go through an IdP — AC27 is OAuth-only).
//
//   mode: "oauth_completed"
//     - Body: {} — the client has just completed signInWithOAuth({
//       prompt:'login', max_age:300 }) and returned to this page.
//     - Reads the current session's `auth_time` claim (from the JWT
//       access token) and issues a reauth event bound to that claim.
//       The database caps the proof deadline using this auth_time.
//
// Returns: { event_id } on success; 401 on auth failure or stale
// session; 400 on malformed body.
//
// CSRF protection: validateOrigin.

import { NextResponse } from "next/server";
import { isUuid } from "@/lib/is-uuid";
import { createClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { issueDsarExportProof } from "@/server/dsar-export";
import { readDsarSessionClaims } from "@/server/dsar-reauth";
import { reportSilentFallback } from "@/server/observability";
import {
  boundedAuthGetUser,
  boundedAuthGetSession,
} from "@/server/request-auth";

async function issueProof(userId: string, sessionId: string, oauthAuthTime?: number) {
  try {
    const eventId = await issueDsarExportProof(userId, sessionId, oauthAuthTime);
    if (eventId) return NextResponse.json({ event_id: eventId });
    return NextResponse.json({ error: "Step-up reauthentication required" }, { status: 401 });
  } catch {
    reportSilentFallback(new Error("DSAR proof issuance failed"), { feature: "dsar", op: "proof-issuance" });
    return NextResponse.json({ error: "Could not verify this request. Please try again." }, { status: 503 });
  }
}

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("dashboard/settings/privacy/reauth", origin);

  const supabase = await createClient();
  const userData = await boundedAuthGetUser(supabase);
  if (!userData?.user || !userData.user.email) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  const user = userData.user as { id: string; email: string };

  const sessionData = await boundedAuthGetSession(supabase);
  const session = sessionData?.session;
  if (!session) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  const claims = readDsarSessionClaims(session.access_token);
  // session_id MUST come from the JWT claim (the Supabase Session
  // object has no top-level `session_id`). Fail-loud rather than
  // degrade to user-bind — see dsar-reauth.getActiveSessionId for
  // the canonical resolver this mirrors.
  const sessionId = claims?.session_id ?? claims?.ses_id;
  if (claims?.sub !== user.id || !isUuid(sessionId)) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const body = (await request.json().catch(() => null)) as
    | { mode?: "password" | "oauth_completed"; password?: string }
    | null;

  if (body?.mode === "password") {
    if (typeof body.password !== "string" || body.password.length === 0) {
      return NextResponse.json({ error: "Missing password" }, { status: 400 });
    }
    // Bounded remote sign-in — the same GoTrue cold-stall class as
    // getUser (#8978 sweep; counsel C1: the published ~10s reauth bound
    // claim must cover this leg). Timeout lands on the SAME 401 arm the
    // route already has for a failed verification — fail-closed either way.
    let signedInToken: string | undefined;
    {
      let timer: ReturnType<typeof setTimeout> | undefined;
      const outcome = await Promise.race([
        supabase.auth
          .signInWithPassword({ email: user.email, password: body.password })
          .then(({ data, error }) => error ? undefined : data.session?.access_token)
          .catch(() => undefined),
        new Promise<{ kind: "timeout" }>((resolve) => {
          timer = setTimeout(
            () => resolve({ kind: "timeout" }),
            Math.max(Number(process.env.SOLEUR_AUTH_GETUSER_TIMEOUT_MS) || 10_000, 1),
          );
        }),
      ]);
      clearTimeout(timer);
      signedInToken = typeof outcome === "string" ? outcome : undefined;
    }
    const newClaims = readDsarSessionClaims(signedInToken);
    const newSessionId = newClaims?.session_id ?? newClaims?.ses_id;
    if (newClaims?.sub !== user.id || !isUuid(newSessionId)) {
      return NextResponse.json(
        { error: "Password verification failed" },
        { status: 401 },
      );
    }
    // The cookie client adopts the session returned by password sign-in.
    return issueProof(user.id, newSessionId);
  }

  if (body?.mode === "oauth_completed") {
    if (typeof claims.auth_time !== "number" || !Number.isFinite(claims.auth_time)) {
      // No auth_time in the JWT — either the IdP didn't supply one or
      // the session isn't OAuth-derived. RK4 + AC27: refuse rather
      // than fall back to "trust the session" so a misconfigured IdP
      // cannot bypass the reauth gate.
      return NextResponse.json(
        {
          error: "OAuth provider did not return an auth_time claim",
          remediation:
            "Log out and back in via the OAuth provider; if the " +
            "problem persists, use the password re-entry path or " +
            "contact legal@jikigai.com.",
        },
        { status: 401 },
      );
    }
    return issueProof(user.id, sessionId, claims.auth_time);
  }

  return NextResponse.json(
    { error: "Missing or unrecognised mode" },
    { status: 400 },
  );
}
