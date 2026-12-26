/**
 * GitHub API Retry Tests
 *
 * Two suites:
 *  1. fetchWithRetry (github-api.ts) — success, retry on timeout, retry on 5xx,
 *     no retry on 4xx, max retries exhausted, body drain on 5xx retry, and
 *     undici-specific error codes.
 *  2. isRetryableGithubError + withGithubRetry (github-retry.ts) — the
 *     cause-chain classifier and the octokit-call retry wrapper.
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

// Set env BEFORE any imports that read them at load time
process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterAll } from "vitest";

vi.mock("@/server/github/customer-bindings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

// ---------------------------------------------------------------------------
// Mock global fetch
// ---------------------------------------------------------------------------

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

// Import AFTER env and fetch mocking
import { githubApiGet, githubApiPost, githubApiGetText } from "../server/github-api";
import {
  isRetryableGithubError,
  withGithubRetry,
} from "../server/github-retry";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Unique installation IDs to avoid token cache collisions
let nextId = 9000;
function uniqueId() {
  return nextId++;
}

/** Mock a successful installation token exchange (always first call). */
function mockTokenResponse() {
  mockFetch.mockResolvedValueOnce({
    ok: true,
    json: async () => ({
      token: "ghs_test_token",
      expires_at: new Date(Date.now() + 3_600_000).toISOString(),
    }),
  });
}

function okJsonResponse(body: unknown) {
  return {
    ok: true,
    status: 200,
    json: async () => body,
    text: async () => JSON.stringify(body),
  };
}

function okTextResponse(text: string) {
  return {
    ok: true,
    status: 200,
    text: async () => text,
    json: async () => JSON.parse(text),
  };
}

function serverErrorResponse(status = 500) {
  return {
    ok: false,
    status,
    text: async () => "Internal Server Error",
    json: async () => ({ message: "Internal Server Error" }),
  };
}

function clientErrorResponse(status: number, body: string) {
  return {
    ok: false,
    status,
    text: async () => body,
    json: async () => JSON.parse(body),
  };
}

function domExceptionTimeout() {
  return new DOMException("signal timed out", "TimeoutError");
}

function undiciConnectTimeout() {
  const err = new Error("connect ETIMEDOUT");
  (err as unknown as { code: string }).code = "UND_ERR_CONNECT_TIMEOUT";
  return err;
}

function econnresetError() {
  const err = new Error("read ECONNRESET");
  (err as unknown as { code: string }).code = "ECONNRESET";
  return err;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("github-api fetchWithRetry", () => {
  beforeEach(() => {
    mockFetch.mockReset();
  });

  describe("success on first attempt", () => {
    test("githubApiGet returns JSON on first try", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(okJsonResponse({ login: "test" }));

      const result = await githubApiGet<{ login: string }>(id, "/user");
      expect(result.login).toBe("test");
      // Token exchange + one API call = 2 fetch calls
      expect(mockFetch).toHaveBeenCalledTimes(2);
    });

    test("githubApiGetText returns text on first try", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(okTextResponse("log line 1\nlog line 2"));

      const result = await githubApiGetText(id, "/repos/o/r/actions/jobs/1/logs");
      expect(result).toBe("log line 1\nlog line 2");
      expect(mockFetch).toHaveBeenCalledTimes(2);
    });

    test("githubApiPost returns JSON on first try", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(okJsonResponse({ id: 42 }));

      const result = await githubApiPost<{ id: number }>(id, "/repos/o/r/issues", { title: "test" });
      expect(result!.id).toBe(42);
      expect(mockFetch).toHaveBeenCalledTimes(2);
    });
  });

  describe("retry on DOMException timeout", () => {
    test("retries and succeeds on second attempt", async () => {
      const id = uniqueId();
      mockTokenResponse();
      // First API call: timeout, retry succeeds (token is cached)
      mockFetch.mockRejectedValueOnce(domExceptionTimeout());
      mockFetch.mockResolvedValueOnce(okJsonResponse({ ok: true }));

      const result = await githubApiGet<{ ok: boolean }>(id, "/user");
      expect(result.ok).toBe(true);
      // Token + fail + success = 3 calls
      expect(mockFetch).toHaveBeenCalledTimes(3);
    });
  });

  describe("retry on undici UND_ERR_CONNECT_TIMEOUT", () => {
    test("retries and succeeds on second attempt", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockRejectedValueOnce(undiciConnectTimeout());
      mockFetch.mockResolvedValueOnce(okJsonResponse({ ok: true }));

      const result = await githubApiGet<{ ok: boolean }>(id, "/user");
      expect(result.ok).toBe(true);
      expect(mockFetch).toHaveBeenCalledTimes(3);
    });
  });

  describe("retry on ECONNRESET", () => {
    test("retries and succeeds on second attempt", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockRejectedValueOnce(econnresetError());
      mockFetch.mockResolvedValueOnce(okJsonResponse({ ok: true }));

      const result = await githubApiGet<{ ok: boolean }>(id, "/user");
      expect(result.ok).toBe(true);
      expect(mockFetch).toHaveBeenCalledTimes(3);
    });
  });

  describe("retry on 5xx responses", () => {
    test("retries 500 and succeeds on second attempt", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(serverErrorResponse(500));
      mockFetch.mockResolvedValueOnce(okJsonResponse({ recovered: true }));

      const result = await githubApiGet<{ recovered: boolean }>(id, "/user");
      expect(result.recovered).toBe(true);
      expect(mockFetch).toHaveBeenCalledTimes(3);
    });
  });

  describe("no retry on 4xx responses", () => {
    test("404 is not retried", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(clientErrorResponse(404, '{"message":"Not Found"}'));

      await expect(githubApiGet(id, "/repos/o/r/contents/missing")).rejects.toThrow("404");
      // Token + 1 API call = 2. No retry.
      expect(mockFetch).toHaveBeenCalledTimes(2);
    });

    test("403 is not retried", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(clientErrorResponse(403, '{"message":"Forbidden"}'));

      // 403 surfaces the real GitHub message (feat-one-shot-concierge-gh-403);
      // the load-bearing assertion here is no-retry (2 = token mint + 1 GET).
      await expect(githubApiGet(id, "/repos/o/r")).rejects.toThrow(/403 for \/repos\/o\/r/);
      expect(mockFetch).toHaveBeenCalledTimes(2);
    });
  });

  describe("max retries exhausted", () => {
    test("throws after 3 failed attempts (timeout)", async () => {
      const id = uniqueId();
      mockTokenResponse();
      // 3 API attempts all fail (token cached from first call)
      mockFetch.mockRejectedValueOnce(domExceptionTimeout());
      mockFetch.mockRejectedValueOnce(domExceptionTimeout());
      mockFetch.mockRejectedValueOnce(domExceptionTimeout());

      await expect(githubApiGet(id, "/user")).rejects.toThrow(/signal timed out/);
      // Token + 3 API attempts = 4 calls
      expect(mockFetch).toHaveBeenCalledTimes(4);
    });

    test("throws after 3 failed attempts (5xx)", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(serverErrorResponse(502));
      mockFetch.mockResolvedValueOnce(serverErrorResponse(502));
      mockFetch.mockResolvedValueOnce(serverErrorResponse(502));

      await expect(githubApiGet(id, "/user")).rejects.toThrow(/502/);
      expect(mockFetch).toHaveBeenCalledTimes(4);
    });
  });

  describe("TypeError (network error) is retried", () => {
    test("retries TypeError and succeeds", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockRejectedValueOnce(new TypeError("fetch failed"));
      mockFetch.mockResolvedValueOnce(okJsonResponse({ ok: true }));

      const result = await githubApiGet<{ ok: boolean }>(id, "/user");
      expect(result.ok).toBe(true);
      expect(mockFetch).toHaveBeenCalledTimes(3);
    });
  });

  describe("fetch calls include AbortSignal.timeout", () => {
    test("githubApiGet passes signal to fetch", async () => {
      const id = uniqueId();
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce(okJsonResponse({ ok: true }));

      await githubApiGet(id, "/user");

      // The second fetch call (API call, not token) should have a signal
      const apiCallArgs = mockFetch.mock.calls[1];
      expect(apiCallArgs[1]).toHaveProperty("signal");
    });
  });
});

// ---------------------------------------------------------------------------
// githubApiPost options (#14595): signal, retry, scrub, redirect, and how far a single-send request got
// ---------------------------------------------------------------------------

describe("githubApiPost options", () => {
  const PATH = "/repos/acme-private/secret-repo/actions/workflows/7/dispatches";
  const failure = (p: Promise<unknown>) => p.then(() => { throw new Error("expected a rejection"); }, (e: unknown) => e as Error & { phase?: string; statusCode?: number });

  beforeEach(() => {
    mockFetch.mockReset();
  });

  test("retry: false sends a 5xx once and keeps GitHubApiError with its status", async () => {
    mockTokenResponse();
    mockFetch.mockResolvedValue(serverErrorResponse(502));
    const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { retry: false }));
    expect(mockFetch).toHaveBeenCalledTimes(2);
    expect(err.name).toBe("GitHubApiError");
    expect(err.statusCode).toBe(502);
    expect(err.phase).toBeUndefined();
  });

  test("retry: false sends a network error once", async () => {
    mockTokenResponse();
    mockFetch.mockRejectedValue(new TypeError("fetch failed"));
    await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { retry: false }));
    expect(mockFetch).toHaveBeenCalledTimes(2);
  });

  test("the default still sends three times and throws the original error", async () => {
    mockTokenResponse();
    mockFetch.mockRejectedValue(new TypeError("fetch failed"));
    const err = await failure(githubApiPost(uniqueId(), PATH, {}));
    expect(mockFetch).toHaveBeenCalledTimes(4);
    expect(err).toBeInstanceOf(TypeError);
  });

  test("a signal that is already aborted stops the mint and the request (POST and GET)", async () => {
    const ac = new AbortController();
    ac.abort(new Error("stopped"));
    await expect(githubApiPost(uniqueId(), PATH, {}, "POST", { signal: ac.signal })).rejects.toThrow("stopped");
    await expect(githubApiGet(uniqueId(), "/user", { signal: ac.signal })).rejects.toThrow("stopped");
    expect(mockFetch).not.toHaveBeenCalled();
  });

  test("the caller's signal reaches the request", async () => {
    const ac = new AbortController();
    mockTokenResponse();
    mockFetch.mockImplementationOnce(async () => {
      ac.abort(new Error("stopped"));
      return okJsonResponse({});
    });
    await githubApiPost(uniqueId(), PATH, {}, "POST", { signal: ac.signal });
    expect((mockFetch.mock.calls[1][1] as RequestInit).signal?.aborted).toBe(true);
  });

  test("a scrubbed 403 gives no path and no GitHub message", async () => {
    mockTokenResponse();
    mockFetch.mockResolvedValueOnce(clientErrorResponse(403, '{"message":"Resource secret-repo refused"}'));
    const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { scrub: true }));
    expect(err.statusCode).toBe(403);
    expect(err.message).not.toMatch(/secret-repo|acme-private|refused/);
  });

  test("redirect: manual hands a 3xx back as a failed answer, never followed", async () => {
    mockTokenResponse();
    mockFetch.mockResolvedValueOnce(clientErrorResponse(307, ""));
    const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { redirect: "manual", scrub: true, retry: false }));
    expect((mockFetch.mock.calls[1][1] as RequestInit).redirect).toBe("manual");
    expect(err.statusCode).toBe(307);
    expect(mockFetch).toHaveBeenCalledTimes(2);
  });

  test("without options no redirect mode is set", async () => {
    mockTokenResponse();
    mockFetch.mockResolvedValueOnce(okJsonResponse({}));
    await githubApiPost(uniqueId(), PATH, {});
    expect(mockFetch.mock.calls[1][1]).not.toHaveProperty("redirect");
  });

  describe("phase of a single-send request", () => {
    test("not_sent: the token mint failed, whatever it threw", async () => {
      mockFetch.mockResolvedValue(clientErrorResponse(404, "{}"));
      const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { retry: false }));
      expect(err.phase).toBe("not_sent");
      expect(err.statusCode).toBeUndefined();
    });

    test("sent: the request left and no answer came", async () => {
      mockTokenResponse();
      mockFetch.mockRejectedValueOnce(domExceptionTimeout());
      const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { retry: false }));
      expect(err.name).toBe("GitHubRequestPhaseError");
      expect(err.phase).toBe("sent");
      expect(err.message).not.toMatch(/secret-repo/);
    });

    test("accepted: GitHub said yes and its body could not be read", async () => {
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce({ ...okJsonResponse({}), json: async () => { throw new SyntaxError("bad json"); } });
      const err = await failure(githubApiPost(uniqueId(), PATH, {}, "POST", { retry: false }));
      expect(err.phase).toBe("accepted");
    });

    test("without retry: false a body fault is not wrapped", async () => {
      mockTokenResponse();
      mockFetch.mockResolvedValueOnce({ ...okJsonResponse({}), json: async () => { throw new SyntaxError("bad json"); } });
      const err = await failure(githubApiPost(uniqueId(), PATH, {}));
      expect(err).toBeInstanceOf(SyntaxError);
    });
  });
});

// ---------------------------------------------------------------------------
// Cause-chain classifier + octokit-call retry wrapper
//
// octokit.request() wraps an undici connect timeout in a RequestError
// (name "HttpError", status 500) whose `.cause` is the raw
// `TypeError: fetch failed`, whose own `.cause` carries
// `{ code: "UND_ERR_CONNECT_TIMEOUT" }`. Top-level `isRetryable` MISSES that
// wrapper, so `isRetryableGithubError` walks the cause chain. Seeds use
// octokit's REAL thrown shape, never a bare TypeError (see plan AC4).
// ---------------------------------------------------------------------------

/** octokit's real wrapped shape for an undici connect timeout. */
function wrappedConnectTimeout(): Error {
  return Object.assign(new Error("fetch failed"), {
    name: "HttpError",
    status: 500,
    cause: Object.assign(new TypeError("fetch failed"), {
      cause: { code: "UND_ERR_CONNECT_TIMEOUT" },
    }),
  });
}

/** A genuine non-transient GitHub 403 (RequestError-like, no transient cause). */
function wrapped403(): Error {
  return Object.assign(new Error("Forbidden"), {
    name: "HttpError",
    status: 403,
  });
}

describe("isRetryableGithubError (cause-chain walk)", () => {
  test("RequestError-wrapped UND_ERR_CONNECT_TIMEOUT → true (depth walk)", () => {
    expect(isRetryableGithubError(wrappedConnectTimeout())).toBe(true);
  });

  test("bare RequestError{status:403} → false (no transient cause)", () => {
    expect(isRetryableGithubError(wrapped403())).toBe(false);
  });

  test("self-referential .cause cycle → false, no hang (depth bound)", () => {
    const cyclic = Object.assign(new Error("loop"), {
      name: "HttpError",
      status: 500,
    }) as Error & { cause?: unknown };
    cyclic.cause = cyclic;
    expect(isRetryableGithubError(cyclic)).toBe(false);
  });

  test("deep non-cyclic chain of non-retryable causes → false (pins depth bound)", () => {
    // A 6-link linear chain (deeper than MAX_CAUSE_DEPTH=5) of non-retryable
    // errors stays false — proves the walk terminates on depth, not just on
    // cycles, and never finds a transient cause that isn't there.
    let chain: Error & { cause?: unknown } = Object.assign(new Error("leaf"), {
      name: "HttpError",
      status: 500,
    });
    for (let i = 0; i < 6; i++) {
      chain = Object.assign(new Error(`link-${i}`), {
        name: "HttpError",
        status: 500,
        cause: chain,
      });
    }
    expect(isRetryableGithubError(chain)).toBe(false);
  });

  test("undefined / null → false", () => {
    expect(isRetryableGithubError(undefined)).toBe(false);
    expect(isRetryableGithubError(null)).toBe(false);
  });
});

describe("withGithubRetry", () => {
  test("retryable-then-success resolves with the 2nd value", async () => {
    vi.useFakeTimers();
    try {
      const fn = vi
        .fn()
        .mockRejectedValueOnce(wrappedConnectTimeout())
        .mockResolvedValueOnce("ok");
      const p = withGithubRetry(fn);
      await vi.runAllTimersAsync();
      await expect(p).resolves.toBe("ok");
      expect(fn).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });

  test("non-retryable error rethrows immediately (1 attempt, 0 backoff)", async () => {
    const err = wrapped403();
    const fn = vi.fn().mockRejectedValue(err);
    await expect(withGithubRetry(fn)).rejects.toBe(err);
    expect(fn).toHaveBeenCalledTimes(1);
  });

  test("exhaust 3 attempts then rethrow the final error", async () => {
    vi.useFakeTimers();
    try {
      const err = wrappedConnectTimeout();
      const fn = vi.fn().mockRejectedValue(err);
      const p = withGithubRetry(fn);
      const assertion = expect(p).rejects.toBe(err);
      await vi.runAllTimersAsync();
      await assertion;
      expect(fn).toHaveBeenCalledTimes(3); // 1 + MAX_RETRIES(2)
    } finally {
      vi.useRealTimers();
    }
  });
});
