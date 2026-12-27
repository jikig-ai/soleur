import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { createServiceClient } from "@/lib/supabase/service";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isUuid } from "@/lib/is-uuid";
import {
  declineWorkspaceInvitation,
  isIntendedInvitee,
  readInvitationForIdentity,
  type InviteeIdentityRow,
} from "@/server/workspace-invitations";
import {
  verifiedUserId,
  boundedAuthGetUser,
  sessionJwtEmailForVerifiedUser,
} from "@/server/request-auth";

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/workspace/decline-invite", origin);

  const supabase = await createClient();
  const userId = await verifiedUserId(request);
  if (!userId) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }

  let body: { invitationId?: unknown };
  try {
    body = (await request.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400 });
  }

  // Shape-checked before the read, so caller text never reaches the database
  // error path (and from there Sentry).
  if (!isUuid(body.invitationId)) {
    return NextResponse.json({ error: "invalid_body" }, { status: 400 });
  }

  // The identity check below is never skipped: a failed read is 503 and an
  // absent row 404, both before the RPC (readInvitationForIdentity).
  const read = await readInvitationForIdentity<InviteeIdentityRow>(
    createServiceClient(),
    body.invitationId,
    "invitee_user_id, invitee_email",
    "decline.read-invitation",
  );
  if (!read.ok) {
    return NextResponse.json({ error: read.error }, { status: read.status });
  }
  const invRow = read.row;

  // The email leg decides only when the invitation has no invitee_user_id and
  // still has an invitee_email (an anonymised row matches no one, so its
  // caller's email is never fetched). Read the caller's email from the local
  // session JWT (accepted only when the token's `sub` agrees with the verified
  // id; the helper enforces it); if the JWT cannot supply it, re-verify
  // remotely (same pattern as pending-invites).
  let callerEmail: string | null = null;
  if (!invRow.invitee_user_id && invRow.invitee_email != null) {
    callerEmail = await sessionJwtEmailForVerifiedUser(supabase, userId);
    if (callerEmail === null) {
      const userData = await boundedAuthGetUser(supabase);
      callerEmail = userData?.user?.email ?? null;
    }
  }

  if (!isIntendedInvitee(invRow, userId, callerEmail)) {
    return NextResponse.json(
      { error: "not_intended_invitee" },
      { status: 403 },
    );
  }

  const result = await declineWorkspaceInvitation(body.invitationId, userId);

  if (!result.ok) {
    const status =
      result.reason === "invitation_not_found"
        ? 404
        : result.reason === "not_intended_invitee"
          ? 403
          : result.reason === "already_accepted" || result.reason === "already_declined"
            ? 409
            : 500;
    return NextResponse.json({ error: result.reason }, { status });
  }

  return NextResponse.json({ ok: true });
}
