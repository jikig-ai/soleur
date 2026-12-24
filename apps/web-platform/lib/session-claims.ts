// Client-safe readers for JWT-hook session claims (ADR-044, migration 060/079).
//
// These are pure functions over a decoded Supabase session — NO server
// dependencies. They live in `lib/` (not `server/workspace-resolver.ts`) so
// `"use client"` components (e.g. the workspace switcher) can read the active
// workspace/org claim WITHOUT pulling the server observability/pino module into
// the browser bundle (serverExternalPackages only externalizes the server
// chunk; a transitive pino import would bundle client-side). See
// 2026-04-23-render-time-scrub-sentinels-and-client-bundle-boundaries.md.
//
// `server/workspace-resolver.ts` re-exports these for server callers.

export interface SessionLike {
  user?: {
    id?: string;
    app_metadata?: {
      current_organization_id?: string;
      current_workspace_id?: string;
    } & Record<string, unknown>;
  };
}

/**
 * @deprecated Reads from `getUser().app_metadata` which returns the stored
 * `raw_app_meta_data` — the JWT hook's `current_organization_id` claim is
 * NOT persisted there. Use `resolveCurrentOrganizationId` instead.
 */
export function getCurrentOrganizationId(
  session: SessionLike | null | undefined,
): string | null {
  return session?.user?.app_metadata?.current_organization_id ?? null;
}

/**
 * Reads the JWT hook's `current_workspace_id` claim from a session ACCESS
 * TOKEN (ADR-044, migration 079). Unlike `getUser().app_metadata`
 * (`raw_app_meta_data`, no hook claims), the decoded access-token claims DO
 * carry hook injections — so the switcher reads the claim from the session
 * JWT, not `getUser()` (AC9). Returns null when the claim is absent (the
 * caller then falls back to the solo workspace via `resolveCurrentWorkspaceId`).
 */
export function getCurrentWorkspaceId(
  session: SessionLike | null | undefined,
): string | null {
  return session?.user?.app_metadata?.current_workspace_id ?? null;
}

/**
 * Closed classes of a session access token (#14596). The browser reads `audience` before it sends an approval decision, and
 * the decide route logs both. Only these words ever leave the reader: never the token, a raw claim, a session id or a
 * provider name.
 */
export const SESSION_AUDIENCE_CLASSES = ["web", "runtime", "other"] as const;
export type SessionAudienceClass = (typeof SESSION_AUDIENCE_CLASSES)[number];

/**
 * Measures which sign-in methods Owners really use, so that PR-2's check refuses nobody by mistake. Removed when PR-2 merges
 * or by 2027-01-31, whichever is first.
 */
export const SIGN_IN_CLASSES = ["oauth", "otp", "password", "other", "missing"] as const;
export type SignInClass = (typeof SIGN_IN_CLASSES)[number];

/** The payload object of a JWT, or null when it cannot be read. Reads only: it does NOT verify the signature. */
function readTokenClaims(token: string | null | undefined): Record<string, unknown> | null {
  const parts = typeof token === "string" ? token.split(".") : [];
  if (parts.length !== 3) return null;
  try {
    const padded = parts[1].replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(parts[1].length / 4) * 4, "=");
    // `atob` gives one character per byte. That is enough here: every value compared below is ASCII.
    const claims: unknown = JSON.parse(atob(padded));
    return claims !== null && typeof claims === "object" && !Array.isArray(claims) ? (claims as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

function audienceClass(aud: unknown): SessionAudienceClass {
  if (aud === "authenticated") return "web";
  return aud === "soleur-runtime" ? "runtime" : "other";
}

/** A session can hold several methods: the class is the one that stands out (`other`, then `password`, `otp`, `oauth`). */
function signInClass(amr: unknown): SignInClass {
  if (amr === undefined || amr === null) return "missing";
  if (!Array.isArray(amr)) return "other";
  if (amr.length === 0) return "missing";
  const methods = amr.map((m: unknown) => (typeof m === "object" && m !== null ? (m as { method?: unknown }).method : m));
  if (!methods.every((m) => m === "oauth" || m === "otp" || m === "password")) return "other";
  if (methods.includes("password")) return "password";
  return methods.includes("otp") ? "otp" : "oauth";
}

/** Never throws. A token that cannot be read is `other` / `missing`. */
export function classifyAccessToken(token: string | null | undefined): { audience: SessionAudienceClass; signIn: SignInClass } {
  const claims = readTokenClaims(token);
  return { audience: audienceClass(claims?.aud), signIn: signInClass(claims?.amr) };
}
