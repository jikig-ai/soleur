import logger from "@/server/logger";
import { reportSilentFallback } from "@/server/observability";

/**
 * Minimal structural type for the service client's GoTrue admin surface.
 * Only `auth.admin.getUserById` is needed.
 */
interface AdminClientLike {
  auth: {
    admin: {
      getUserById: (id: string) => Promise<{
        data: {
          user: {
            identities?:
              | {
                  provider: string;
                  identity_data?: Record<string, unknown> | null;
                }[]
              | null;
          } | null;
        } | null;
        error: unknown;
      }>;
    };
  };
}

/**
 * Resolve a user's GitHub login (account name) for installation discovery.
 *
 * Mirrors the existing detect-installation/install route behavior exactly:
 *   1. Prefer the provider-controlled GitHub identity from the GoTrue admin API
 *      (`auth.admin.getUserById` → identities → provider === "github" →
 *      identity_data.user_name). `user.identities` from `getUser()` can be null
 *      for email-first users who later linked GitHub, and `user_metadata` is
 *      user-mutable, so neither is trusted here.
 *   2. Fall back to the stored `users.github_username` for email-only users
 *      (the caller passes it in, having already read the `users` row).
 *
 * Returns null when no login can be resolved.
 */
export async function resolveGithubLogin(
  service: AdminClientLike,
  userId: string,
  storedGithubUsername?: string | null,
): Promise<string | null> {
  const provider = await readProviderGithubLogin(service, userId);
  // Fallback: stored github_username for email-only users.
  return provider.login || storedGithubUsername || null;
}

/**
 * Read the provider-controlled GitHub login from the GoTrue admin API.
 * `failed` is true when no login was read AND the lookup errored or threw
 * (logged here), so a caller can tell "no GitHub identity" apart from "could
 * not read identities". A non-string or empty `user_name` counts as no login.
 */
async function readProviderGithubLogin(
  service: AdminClientLike,
  userId: string,
  opts?: { quiet?: boolean },
): Promise<{ login: string | undefined; failed: boolean }> {
  try {
    const { data: adminUser, error: adminError } =
      await service.auth.admin.getUserById(userId);
    if (adminError && !opts?.quiet) {
      logger.error(
        { err: adminError, userId },
        "auth.admin.getUserById failed during login resolution",
      );
    }
    const githubIdentity = adminUser?.user?.identities?.find(
      (i) => i.provider === "github",
    );
    const raw = githubIdentity?.identity_data?.user_name;
    const login = typeof raw === "string" && raw ? raw : undefined;
    return { login, failed: !login && Boolean(adminError) };
  } catch (err) {
    if (!opts?.quiet) {
      logger.error(
        { err, userId },
        "Failed to resolve GitHub identity for login resolution",
      );
    }
    return { login: undefined, failed: true };
  }
}

/** Structural type for the service client's PostgREST `users` read. */
interface UsersReaderLike {
  from: (table: string) => unknown;
}

type UsersRowChain = {
  select: (cols: string) => {
    eq: (
      col: string,
      val: string,
    ) => {
      single: () => PromiseLike<{
        data: { github_username?: string | null } | null;
        error: unknown;
      }>;
    };
  };
};

export type GithubLoginForUserResult =
  | { ok: true; login: string | null }
  | { ok: false };

/**
 * Resolve the caller's GitHub login: the provider identity (GoTrue admin API),
 * else the stored `users.github_username` (written only by the GitHub OAuth
 * callback).
 *
 * A degraded lookup is never reported as "no login": a failed `users` read, or
 * a failed GoTrue lookup with no stored fallback, is mirrored to Sentry and
 * returned as `{ ok: false }` so the caller fails with a 5xx instead of telling
 * a linked user to connect GitHub again. `{ ok: true, login: null }` means the
 * user verifiably has no GitHub login. A missing `users` row is an error too:
 * `handle_new_user` (mig 112) creates it with the auth user, so its absence is
 * a broken invariant that an OAuth round trip could not repair.
 */
export async function resolveGithubLoginForUser(
  service: AdminClientLike & UsersReaderLike,
  userId: string,
  feature: string,
  opts?: { quiet?: boolean },
): Promise<GithubLoginForUserResult> {
  const quiet = opts?.quiet === true;
  const { data: userRow, error } = await (service.from("users") as UsersRowChain)
    .select("github_username")
    .eq("id", userId)
    .single();
  if (error) {
    if (!quiet) {
      reportSilentFallback(error, {
        feature,
        op: "read-github-username",
        extra: { userId },
        message: "users.github_username read failed during GitHub login resolution",
      });
    }
    return { ok: false };
  }
  const provider = await readProviderGithubLogin(service, userId, { quiet });
  const login = provider.login || userRow?.github_username || null;
  if (!login && provider.failed) {
    if (!quiet) {
      // Message path (null first argument): the feature/op tags survive on the
      // Sentry event, which is how a degraded identity read is found per route.
      reportSilentFallback(null, {
        feature,
        op: "read-github-identity",
        extra: { userId },
        message: "auth.admin.getUserById failed with no stored GitHub login to fall back on",
      });
    }
    return { ok: false };
  }
  return { ok: true, login };
}
