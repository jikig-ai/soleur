import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// #14696 — overlapping token mints for one user. Supabase Auth keeps ONE live sign-in token per user, so a second
// `generateLink` voids the first one's token and its `verifyOtp` answers `otp_expired`. The real `tenant.ts` runs here
// against a fake that behaves the same way (test/helpers/fake-gotrue-one-token.ts).
//
const obs = vi.hoisted(() => ({ mirror: vi.fn(), mirrorWarn: vi.fn() }));
vi.mock("@/server/observability", () => ({
  mirrorWithDebounce: obs.mirror,
  mirrorWarnWithDebounce: obs.mirrorWarn,
}));
vi.mock("@/lib/supabase/service", async () => {
  const { gotrue } = await import("../helpers/fake-gotrue-one-token");
  return {
    serverUrl: () => "https://test-project.supabase.co",
    getServiceClient: () => gotrue.serviceClient(),
    createServiceClient: () => gotrue.serviceClient(),
  };
});
vi.mock("@supabase/supabase-js", async () => {
  const { gotrue } = await import("../helpers/fake-gotrue-one-token");
  return { createClient: (...args: Parameters<typeof gotrue.createClient>) => gotrue.createClient(...args) };
});

import {
  _resetTenantCache,
  _setVerifyOtpRetryConfigForTest,
  getFreshTenantClient,
  mintFounderJwt,
  RuntimeAuthError,
} from "@/lib/supabase/tenant";
import { fakeAbortTimeout, fakeAuthError, gotrue, intentUserGone, rateLimited } from "../helpers/fake-gotrue-one-token";

let userSeq = 0;
const newUser = () => `00000000-0000-4000-9000-${String(++userSeq).padStart(12, "0")}`;

/** Past the TTL/4 remint boundary (600 s / 4). */
const STALE_MS = 151_000;

const jtiOf = (client: unknown) => (client as { jti: string }).jti;
const opsOf = (spy: typeof obs.mirror) => spy.mock.calls.map((c) => (c[1] as { op: string }).op);

/** Settle a promise into a value, so a rejection is never unhandled while the clock is being advanced. */
const outcome = <T>(p: Promise<T>) =>
  p.then(
    (value) => ({ value, error: undefined }),
    (error: unknown) => ({ value: undefined, error: error as RuntimeAuthError & { mintFailure?: string } }),
  );

beforeEach(() => {
  vi.useFakeTimers();
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", "synthetic-anon-key");
  gotrue.reset();
  _resetTenantCache();
  _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 0 });
  obs.mirror.mockClear();
  obs.mirrorWarn.mockClear();
});
afterEach(() => {
  _setVerifyOtpRetryConfigForTest(null);
  vi.restoreAllMocks();
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("getFreshTenantClient — one remint per user (#14696)", () => {
  it("1. a stale cache with 3 concurrent callers generates one link and all 3 resolve", async () => {
    const user = newUser();
    await getFreshTenantClient(user);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.links = 0;

    const all = Promise.all([1, 2, 3].map(() => outcome(getFreshTenantClient(user))));
    await vi.advanceTimersByTimeAsync(10);
    const results = await all;

    expect(gotrue.links).toBe(1);
    expect(results.map((r) => r.error)).toEqual([undefined, undefined, undefined]);
    expect(new Set(results.map((r) => jtiOf(r.value)))).toEqual(new Set([gotrue.issued[1]]));
  });

  it("2. a denied cached token with 3 concurrent callers generates one link and nobody gets the denied client", async () => {
    const user = newUser();
    const deniedJti = jtiOf(await getFreshTenantClient(user));
    gotrue.denied.add(deniedJti);
    gotrue.links = 0;

    const all = Promise.all([1, 2, 3].map(() => outcome(getFreshTenantClient(user))));
    await vi.advanceTimersByTimeAsync(10);
    const results = await all;

    expect(gotrue.links).toBe(1);
    expect(results.map((r) => r.error)).toEqual([undefined, undefined, undefined]);
    for (const r of results) expect(jtiOf(r.value)).not.toBe(deniedJti);
  });

  it("6. a shared remint that fails rejects every waiting caller after one link, and the next call mints again", async () => {
    const user = newUser();
    await getFreshTenantClient(user);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.links = 0;
    gotrue.failVerify(2, fakeAuthError("synthetic outage", "unexpected_failure", 500));

    const all = Promise.all([1, 2, 3].map(() => outcome(getFreshTenantClient(user))));
    await vi.advanceTimersByTimeAsync(10);
    const results = await all;

    expect(gotrue.links).toBe(1);
    for (const r of results) expect(r.error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint" });

    await expect(getFreshTenantClient(user)).resolves.toBeDefined();
    expect(gotrue.links).toBe(2);
  });

  it("6. nobody gets a shared remint whose own token is denied", async () => {
    const user = newUser();
    await getFreshTenantClient(user);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.denyIssued = true;

    const all = Promise.all([1, 2, 3].map(() => outcome(getFreshTenantClient(user))));
    await vi.advanceTimersByTimeAsync(50);

    for (const r of await all) expect(r.error).toMatchObject({ cause: "denied_jti" });
  });
});

// The custom server bundle and the Next.js bundle each load their own copy of tenant.ts in one Node process.
describe("two copies of the module in one process (#14696)", () => {
  const secondCopy = async () => {
    vi.resetModules();
    const copy = await import("@/lib/supabase/tenant");
    expect(copy.getFreshTenantClient).not.toBe(getFreshTenantClient);
    return copy;
  };

  it("17. callers in both copies share one mint", async () => {
    const other = await secondCopy();
    const user = newUser();

    const all = Promise.all([outcome(getFreshTenantClient(user)), outcome(other.getFreshTenantClient(user))]);
    await vi.advanceTimersByTimeAsync(10);
    const results = await all;

    expect(results.map((r) => r.error)).toEqual([undefined, undefined]);
    expect(gotrue.links).toBe(1);
    expect(jtiOf(results[1]!.value)).toBe(jtiOf(results[0]!.value));
  });

  it("17. an address one copy looked up is not looked up again by the other", async () => {
    const other = await secondCopy();
    const user = newUser();
    await getFreshTenantClient(user);
    vi.advanceTimersByTime(STALE_MS);
    await other.getFreshTenantClient(user);
    expect(gotrue.links).toBe(2);
    expect(gotrue.getUserCalls).toEqual([user]);
  });

  it("18. a failure created in one copy is a RuntimeAuthError in the other, with its cause and detail", async () => {
    const other = await secondCopy();
    const user = newUser();
    gotrue.replaceBeforeEveryVerify = true;

    const all = Promise.all([outcome(getFreshTenantClient(user)), outcome(other.getFreshTenantClient(user))]);
    await vi.advanceTimersByTimeAsync(5_000);

    for (const { error } of await all) {
      expect(error instanceof RuntimeAuthError).toBe(true);
      expect(error instanceof other.RuntimeAuthError).toBe(true);
      expect(error).toMatchObject({ cause: "jwt_mint", mintFailure: "otp_expired" });
    }
    for (const value of [new Error("x"), null, undefined, "jwt_mint", { cause: "jwt_mint" }]) {
      expect((value as unknown) instanceof RuntimeAuthError).toBe(false);
    }
  });
});

describe("getFreshTenantClient — a mint that never answers (#14696)", () => {
  it("19. rejects every caller at 20 s, and the next call mints again; the late answer changes nothing", async () => {
    const user = newUser();
    const releaseFirst = gotrue.holdVerify(1);

    const all = Promise.all([1, 2, 3].map(() => outcome(getFreshTenantClient(user))));
    let settled = false;
    void all.then(() => (settled = true));
    await vi.advanceTimersByTimeAsync(19_990);
    expect(settled).toBe(false);
    await vi.advanceTimersByTimeAsync(20);

    for (const { error } of await all) {
      expect(error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint" });
      expect(error?.mintFailure).toBeUndefined();
    }
    expect(gotrue.links).toBe(1);
    expect(opsOf(obs.mirror)).toEqual(["mint.deadline_exceeded"]);

    const next = jtiOf(await getFreshTenantClient(user));
    releaseFirst();
    await vi.advanceTimersByTimeAsync(5_000);
    expect(jtiOf(await getFreshTenantClient(user))).toBe(next);
  });

  it("19. an abandoned mint sends no link", async () => {
    const releaseIntent = gotrue.holdIntent(1);
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(20_000);
    expect((await minting).error).toMatchObject({ cause: "jwt_mint" });

    releaseIntent();
    await vi.advanceTimersByTimeAsync(1_000);
    expect(gotrue.links).toBe(0);
  });

  it("19. an abandoned mint whose token was replaced sends no second link", async () => {
    const releaseVerify = gotrue.holdVerify(1);
    gotrue.replaceTokenBefore(1);
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(20_000);
    expect((await minting).error).toMatchObject({ cause: "jwt_mint" });

    releaseVerify();
    await vi.advanceTimersByTimeAsync(5_000);
    expect(gotrue.expired).toBe(1);
    expect(gotrue.links).toBe(1);
    // Nor does it report a retry that never happens.
    expect(obs.mirrorWarn).not.toHaveBeenCalled();
  });

  it("19. a replaced token is not retried, nor reported as retried, when the wait would end past the deadline", async () => {
    _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 500 });
    const releaseVerify = gotrue.holdVerify(1);
    gotrue.replaceTokenBefore(1);
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(19_900);
    releaseVerify();
    await vi.advanceTimersByTimeAsync(5_000);

    expect((await minting).error).toMatchObject({ cause: "jwt_mint", mintFailure: "otp_expired" });
    expect(gotrue.intents).toBe(1);
    expect(obs.mirrorWarn).not.toHaveBeenCalled();
  });

  it("19. an abandoned mint does not retry its second exchange either", async () => {
    gotrue.replaceTokenBefore(1);
    const releaseVerify = gotrue.holdVerify(2);
    gotrue.failVerify(2, rateLimited());
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(20_000);
    await minting;

    releaseVerify();
    await vi.advanceTimersByTimeAsync(10_000);
    expect(gotrue.verifies).toBe(2);
  });

  it("19. a mint that stops itself at the deadline reports it, also when no timer has", async () => {
    const releaseIntent = gotrue.holdIntent(1);
    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(20_000);
    releaseIntent();

    expect((await minting).error).toMatchObject({ cause: "jwt_mint" });
    expect(opsOf(obs.mirror)).toEqual(["mint.deadline_exceeded"]);
  });

  it("19. a rate-limited exchange is not retried when the wait would end past the deadline", async () => {
    _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 500 });
    const releaseVerify = gotrue.holdVerify(1);
    gotrue.failVerify(1, rateLimited());
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(19_900);
    releaseVerify();
    await vi.advanceTimersByTimeAsync(5_000);

    expect((await minting).error).toMatchObject({ cause: "jwt_mint", mintFailure: "over_request_rate_limit" });
    expect(gotrue.verifies).toBe(1);
  });

  it("19. an abandoned mint does not retry a rate-limited exchange", async () => {
    const releaseVerify = gotrue.holdVerify(1);
    gotrue.failVerify(1, rateLimited());
    const minting = outcome(getFreshTenantClient(newUser()));
    await vi.advanceTimersByTimeAsync(20_000);
    await minting;

    releaseVerify();
    await vi.advanceTimersByTimeAsync(10_000);
    expect(gotrue.verifies).toBe(1);
  });

  it("19. a deny lookup that never answers: the caller gets its client after 10 s, and it is reported", async () => {
    vi.spyOn(AbortSignal, "timeout").mockImplementation(fakeAbortTimeout);
    gotrue.hung.add("is_jti_denied");
    let settled = false;
    const run = outcome(getFreshTenantClient(newUser()));
    void run.then(() => (settled = true));

    await vi.advanceTimersByTimeAsync(9_990);
    expect(settled).toBe(false);
    await vi.advanceTimersByTimeAsync(20);

    expect(jtiOf((await run).value)).toBe(gotrue.issued[0]);
    expect(opsOf(obs.mirror)).toEqual(["is_jti_denied.error"]);
  });

  it("19. control: a mint that answers in time leaves no timer behind", async () => {
    await getFreshTenantClient(newUser());
    expect(vi.getTimerCount()).toBe(0);
  });
});

describe("mintFounderJwt — one retry when its token was replaced (#14696)", () => {
  it("3. resolves on the second attempt, after the wait, with the intent row written before each link", async () => {
    _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 500 });
    vi.spyOn(Math, "random").mockReturnValue(0);
    gotrue.replaceTokenBefore(1);

    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(249);
    expect(gotrue.expired).toBe(1);
    expect(gotrue.links).toBe(1);
    await vi.advanceTimersByTimeAsync(1);
    expect(gotrue.links).toBe(2);

    const { value, error } = await minting;
    expect(error).toBeUndefined();
    expect(value?.jti).toBe(gotrue.issued[0]);
    expect(gotrue.steps).toEqual(["intent", "link", "verify", "intent", "link", "verify", "accepted"]);

    // Recovered: one warning with its own op and message, and no error report.
    expect(obs.mirror).not.toHaveBeenCalled();
    expect(obs.mirrorWarn).toHaveBeenCalledTimes(1);
    const [err, ctx, , errorClass] = obs.mirrorWarn.mock.calls[0]!;
    expect(err).toBeNull();
    expect(ctx).toMatchObject({ feature: "tenant-jwt", op: "mint.otp_expired_retry", message: expect.any(String) });
    expect(errorClass).toBe("mint.otp_expired_retry");
  });

  it("4. rejects with jwt_mint after exactly 2 links when both tokens were replaced", async () => {
    gotrue.replaceBeforeEveryVerify = true;

    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(5_000);
    const { error } = await minting;

    expect(gotrue.links).toBe(2);
    expect(gotrue.verifies).toBe(2);
    expect(gotrue.intents).toBe(2);
    expect(error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint", mintFailure: "otp_expired" });
    expect(error).not.toHaveProperty("code");
    expect(opsOf(obs.mirror)).toEqual(["mint.verify_otp_error"]);
    expect(obs.mirror.mock.calls[0]![1]).toMatchObject({ extra: { code: "otp_expired", attempts: 2 } });
  });

  it("5. keeps one 429 budget across both attempts", async () => {
    gotrue.failEveryVerify(rateLimited());
    gotrue.failVerify(2, fakeAuthError("Email link is invalid or has expired", "otp_expired", 403));

    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(60_000);
    const { error } = await minting;

    expect(gotrue.links).toBe(2);
    // 429, otp_expired, then 429 three times: the third retry is the last one.
    expect(gotrue.verifies).toBe(5);
    expect(error).toMatchObject({ cause: "jwt_mint", mintFailure: "over_request_rate_limit" });
  });

  it("5. generates no second link when the second intent row cannot be written", async () => {
    const user = newUser();
    gotrue.replaceTokenBefore(1);
    gotrue.failIntent(2, intentUserGone(user));

    const minting = outcome(mintFounderJwt(user));
    await vi.advanceTimersByTimeAsync(5_000);
    const { error } = await minting;

    expect(gotrue.intents).toBe(2);
    expect(gotrue.links).toBe(1);
    expect(error).toMatchObject({ cause: "jwt_mint", mintFailure: "user_gone" });

    // The database error holds the deleted user's raw id in `details`, so it is not passed on. `extra.userId` is hashed
    // by the reporter.
    const [err, ctx] = obs.mirror.mock.calls[0]!;
    expect(err).toBeNull();
    expect(ctx).toMatchObject({ op: "mint.intent_upsert_error", message: expect.any(String), extra: { code: "23503" } });
  });

  it("5. control: any other verifyOtp error is not retried", async () => {
    gotrue.failEveryVerify(fakeAuthError("synthetic outage", "unexpected_failure", 500));

    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(5_000);
    const { error } = await minting;

    expect(gotrue.links).toBe(1);
    expect(error).toMatchObject({ cause: "jwt_mint" });
    expect(error?.mintFailure).toBeUndefined();
  });

  it("7. never returns another user's token, and forgets the cached email", async () => {
    const user = newUser();
    const other = newUser();
    gotrue.subOverride = () => other;

    const { error } = await outcome(mintFounderJwt(user));

    expect(error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint" });
    expect(opsOf(obs.mirror)).toEqual(["mint.sub_mismatch"]);
    expect(JSON.stringify(obs.mirror.mock.calls)).not.toContain(other);

    gotrue.subOverride = null;
    await mintFounderJwt(user);
    expect(gotrue.getUserCalls).toEqual([user, user]);
  });

  it("7. never returns another user's token from the retry either", async () => {
    const other = newUser();
    gotrue.subOverride = () => other;
    gotrue.replaceTokenBefore(1);

    const minting = outcome(mintFounderJwt(newUser()));
    await vi.advanceTimersByTimeAsync(5_000);

    expect((await minting).error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint" });
    expect(gotrue.links).toBe(2);
    expect(opsOf(obs.mirror)).toEqual(["mint.sub_mismatch"]);
  });

  it.each([
    ["the email lookup", () => void (gotrue.getUserError = rateLimited()), "mint.get_user_error"],
    ["generateLink", () => void (gotrue.linkError = rateLimited()), "mint.generate_link_error"],
  ])("20. the per-IP limit on %s is named, so no caller retries it", async (_name, script, op) => {
    script();
    const { error } = await outcome(mintFounderJwt(newUser()));
    expect(error).toMatchObject({ cause: "jwt_mint", mintFailure: "over_request_rate_limit" });
    expect(opsOf(obs.mirror)).toEqual([op]);
  });

  it("21. a token whose payload is JSON null is an auth failure, not a TypeError", async () => {
    gotrue.jwtOverride = `x.${Buffer.from("null").toString("base64url")}.x`;
    const { error } = await outcome(mintFounderJwt(newUser()));
    expect(error).toMatchObject({ name: "RuntimeAuthError", cause: "jwt_mint" });
  });

  it("7. control: a sub that differs only in case is the same user", async () => {
    gotrue.subOverride = (id) => id.toUpperCase();
    await expect(mintFounderJwt("0000abcd-0000-4000-9000-0000000000ab")).resolves.toBeDefined();
  });
});
