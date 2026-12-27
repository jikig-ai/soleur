/**
 * A synthesized GoTrue that keeps ONE live sign-in token per user, as the real one does (#14696): a second
 * `generateLink` for a user voids the first one's token, and `verifyOtp` on a voided or used token answers
 * `otp_expired`. Every call yields once, so concurrent callers interleave and fake timers do not stall.
 *
 * One shared instance: the `vi.mock` factories and the test body import the same module.
 */

export interface FakeAuthError extends Error {
  code?: string;
  status?: number;
}

export function fakeAuthError(message: string, code?: string, status?: number): FakeAuthError {
  const err: FakeAuthError = new Error(message);
  err.name = "AuthApiError";
  if (code !== undefined) err.code = code;
  if (status !== undefined) err.status = status;
  return err;
}

export const otpExpired = () => fakeAuthError("Email link is invalid or has expired", "otp_expired", 403);
export const rateLimited = () => fakeAuthError("Request rate limit reached", "over_request_rate_limit", 429);
/** The per-user hourly ceiling: the hook's raise reaches the client in `message`, with no `code`. */
export const mintRateExceeded = () => fakeAuthError("mint_rate_exceeded");
export const intentUserGone = (userId = "synthetic-user") => ({
  code: "23503",
  message: "violates foreign key constraint",
  details: `Key (user_id)=(${userId}) is not present in table "users".`,
});
export const userNotFound = () => fakeAuthError("User not found", "user_not_found", 404);

/** An RPC that never answers. Like postgrest-js, it answers `{ error }` when its abort signal fires. */
const hungRpc = () => {
  let abort!: (answer: RpcAnswer) => void;
  const pending = new Promise<RpcAnswer>((resolve) => {
    abort = resolve;
  });
  return Object.assign(pending, {
    abortSignal(signal: AbortSignal) {
      signal.addEventListener("abort", () => abort({ data: null, error: { message: "synthetic timeout" } }));
      return pending;
    },
  });
};

/** `AbortSignal.timeout` runs on a native timer; put it on the test's fake clock. Undone by `vi.restoreAllMocks`. */
export const fakeAbortTimeout = (ms: number): AbortSignal => {
  const controller = new AbortController();
  setTimeout(() => controller.abort(), ms);
  return controller.signal;
};

type Step = "intent" | "link" | "verify" | "accepted";
type RpcAnswer = { data: unknown; error: unknown };

const b64url = (value: unknown): string => Buffer.from(JSON.stringify(value), "utf8").toString("base64url");
const EMAIL_SUFFIX = "@soleur.test";

class FakeGoTrue {
  /** Ordered record of the mint steps, across users. */
  steps: Step[] = [];
  getUserCalls: string[] = [];
  links = 0;
  verifies = 0;
  intents = 0;
  /** How many `verifyOtp` calls answered `otp_expired`. */
  expired = 0;
  /** Every issued `jti`, in order. */
  issued: string[] = [];
  denied = new Set<string>();
  /** Every newly issued token lands on the deny list. */
  denyIssued = false;
  /** The `sub` baked into a token, when it must differ from the user it was asked for. */
  subOverride: ((userId: string) => string) | null = null;
  getUserError: FakeAuthError | null = null;
  linkError: FakeAuthError | null = null;
  /** RPCs that never answer. */
  hung = new Set<"is_jti_denied" | "is_workspace_member">();
  /** Returned as the access token instead of a real one. */
  jwtOverride: string | null = null;
  /** `is_workspace_member` answers, in order; the last one repeats. */
  membership: RpcAnswer[] = [{ data: true, error: null }];
  membershipChecks = 0;
  repoUrl = "https://github.com/synthetic/repo";
  /** Another server replaces the token before EVERY `verifyOtp`. */
  replaceBeforeEveryVerify = false;

  private live = new Map<string, string>();
  private replaceBefore = new Set<number>();
  private verifyErrors = new Map<number, FakeAuthError>();
  private everyVerifyError: FakeAuthError | null = null;
  private intentErrors = new Map<number, { code: string; message: string; details?: string }>();
  private holds = new Map<string, Promise<void>>();
  private seq = 0;

  reset(): void {
    Object.assign(this, new FakeGoTrue());
  }

  /** Another server replaces the live token just before the given `verifyOtp` calls (1-based, all users). */
  replaceTokenBefore(...verifyNumbers: number[]): void {
    for (const n of verifyNumbers) this.replaceBefore.add(n);
  }
  failVerify(verifyNumber: number, err: FakeAuthError): void {
    this.verifyErrors.set(verifyNumber, err);
  }
  failEveryVerify(err: FakeAuthError): void {
    this.everyVerifyError = err;
  }
  failIntent(intentNumber: number, err: { code: string; message: string; details?: string }): void {
    this.intentErrors.set(intentNumber, err);
  }
  /** Hold the given `verifyOtp` call until the returned function runs. */
  holdVerify(verifyNumber: number): () => void {
    return this.hold(`verify-${verifyNumber}`);
  }
  /** Hold the given intent upsert until the returned function runs. */
  holdIntent(intentNumber: number): () => void {
    return this.hold(`intent-${intentNumber}`);
  }
  private hold(step: string): () => void {
    let release!: () => void;
    this.holds.set(
      step,
      new Promise<void>((resolve) => {
        release = resolve;
      }),
    );
    return release;
  }

  private newToken(userId: string): string {
    const token = `synthetic-token-${++this.seq}`;
    this.live.set(userId, token);
    return token;
  }

  private issueJwt(userId: string): string {
    const jti = `00000000-0000-4000-8000-${String(++this.seq).padStart(12, "0")}`;
    this.issued.push(jti);
    if (this.denyIssued) this.denied.add(jti);
    const claims = { sub: this.subOverride?.(userId) ?? userId, jti, iat: 1_900_000_000, exp: 1_900_000_600 };
    return `${b64url({ alg: "ES256", typ: "JWT" })}.${b64url(claims)}.synthetic`;
  }

  private async verifyOtp({ token_hash }: { token_hash: string }) {
    const n = ++this.verifies;
    this.steps.push("verify");
    await Promise.resolve();
    await this.holds.get(`verify-${n}`);
    const scripted = this.verifyErrors.get(n) ?? this.everyVerifyError;
    if (scripted) return { data: { session: null }, error: scripted };
    const owner = [...this.live].find(([, token]) => token === token_hash)?.[0];
    if (owner !== undefined && (this.replaceBeforeEveryVerify || this.replaceBefore.has(n))) this.newToken(owner);
    if (owner === undefined || this.live.get(owner) !== token_hash) {
      this.expired += 1;
      return { data: { session: null }, error: otpExpired() };
    }
    this.live.delete(owner);
    this.steps.push("accepted");
    return { data: { session: { access_token: this.jwtOverride ?? this.issueJwt(owner) } }, error: null };
  }

  /** Both service clients: the shared one and the throw-away one used for `verifyOtp`. */
  serviceClient() {
    return {
      from: (_table: string) => ({
        upsert: async (_row: { user_id: string }) => {
          const n = ++this.intents;
          this.steps.push("intent");
          await Promise.resolve();
          await this.holds.get(`intent-${n}`);
          return { data: null, error: this.intentErrors.get(n) ?? null };
        },
      }),
      rpc: (fn: string, args: Record<string, unknown>): Promise<RpcAnswer> => {
        if (fn === "is_jti_denied" && this.hung.has(fn)) return hungRpc();
        return (async () => {
          await Promise.resolve();
          if (fn === "is_jti_denied") return { data: this.denied.has(String(args.p_jti)), error: null };
          return { data: null, error: { message: `unexpected rpc ${fn}` } };
        })();
      },
      auth: {
        admin: {
          getUserById: async (userId: string) => {
            this.getUserCalls.push(userId);
            await Promise.resolve();
            if (this.getUserError) return { data: { user: null }, error: this.getUserError };
            return { data: { user: { id: userId, email: `${userId}${EMAIL_SUFFIX}` } }, error: null };
          },
          generateLink: async ({ email }: { email: string }) => {
            this.links += 1;
            this.steps.push("link");
            if (this.linkError) return { data: null, error: this.linkError };
            const token = this.newToken(email.slice(0, -EMAIL_SUFFIX.length));
            await Promise.resolve();
            return { data: { properties: { hashed_token: token } }, error: null };
          },
        },
        verifyOtp: (args: { token_hash: string }) => this.verifyOtp(args),
      },
    };
  }

  /** The user-scoped client that `createClient` returns. `jti` names the token it carries. */
  tenantClient(authorization: string) {
    const claims = JSON.parse(Buffer.from(authorization.split(".")[1] ?? "", "base64url").toString("utf8")) as {
      jti: string;
    };
    const query = {
      select: () => query,
      eq: () => query,
      maybeSingle: async () => ({ data: { repo_url: this.repoUrl }, error: null }),
    };
    return {
      jti: claims.jti,
      from: (_table: string) => query,
      rpc: (fn: string): Promise<RpcAnswer> => {
        if (fn === "is_workspace_member" && this.hung.has(fn)) {
          this.membershipChecks += 1;
          return hungRpc();
        }
        return (async () => {
          await Promise.resolve();
          if (fn !== "is_workspace_member") return { data: null, error: { message: `unexpected rpc ${fn}` } };
          const answer = this.membership[Math.min(this.membershipChecks, this.membership.length - 1)]!;
          this.membershipChecks += 1;
          return answer;
        })();
      },
    };
  }

  /** Stand-in for `createClient` of `@supabase/supabase-js`. */
  createClient(_url: string, _key: string, opts?: { global?: { headers?: Record<string, string> } }) {
    return this.tenantClient(opts?.global?.headers?.Authorization ?? "");
  }
}

export const gotrue = new FakeGoTrue();
