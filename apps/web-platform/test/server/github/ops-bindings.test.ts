import { generateKeyPairSync } from "node:crypto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { reportSilentFallback } = vi.hoisted(() => ({
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback,
}));

import { AppCredentialsMissingError } from "@/server/github/app-private-key";
import {
  OpsInstallationNotAllowedError,
  isInstallationBindingRefusalError,
  isOpsInstallationNotAllowedError,
} from "@/server/github/installation-errors";
import {
  OPS_ALLOWED_ACCOUNT_IDS,
  _resetOpsBindingStateForTesting,
  assertOpsInstallationAllowed,
  isAllowedOpsInstallationAccount,
  isOpsInstallationAllowed,
} from "@/server/github/ops-bindings";

const ORIGINAL_APP_ID = process.env.GITHUB_APP_ID;
const ORIGINAL_APP_KEY = process.env.GITHUB_APP_PRIVATE_KEY;

function generateSyntheticPem(): string {
  return generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey
    .export({ type: "pkcs8", format: "pem" })
    .toString();
}

function installationResponse(
  id: number,
  account: { id: number; login: string; type: string } | null,
  suspendedAt: string | null = null,
): Response {
  return new Response(
    JSON.stringify({ id, account, suspended_at: suspendedAt }),
    { status: 200, headers: { "Content-Type": "application/json" } },
  );
}

describe("ops-bindings", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-23T08:00:00Z"));
    _resetOpsBindingStateForTesting();
    reportSilentFallback.mockReset();
    process.env.GITHUB_APP_ID = "3261325";
    process.env.GITHUB_APP_PRIVATE_KEY = generateSyntheticPem();
  });

  afterEach(() => {
    _resetOpsBindingStateForTesting();
    vi.unstubAllGlobals();
    vi.useRealTimers();
    if (ORIGINAL_APP_ID === undefined) delete process.env.GITHUB_APP_ID;
    else process.env.GITHUB_APP_ID = ORIGINAL_APP_ID;
    if (ORIGINAL_APP_KEY === undefined) delete process.env.GITHUB_APP_PRIVATE_KEY;
    else process.env.GITHUB_APP_PRIVATE_KEY = ORIGINAL_APP_KEY;
  });

  it("admits only OPS_ALLOWED_ACCOUNT_IDS (145963795) as positive safe integers", () => {
    expect(OPS_ALLOWED_ACCOUNT_IDS).toEqual([145963795]);
    expect(isAllowedOpsInstallationAccount(145963795)).toBe(true);
    expect(isAllowedOpsInstallationAccount(999999999)).toBe(false);
    expect(isAllowedOpsInstallationAccount(0)).toBe(false);
    expect(isAllowedOpsInstallationAccount(-1)).toBe(false);
    expect(isAllowedOpsInstallationAccount(Number.NaN)).toBe(false);
    expect(isAllowedOpsInstallationAccount(145963795.5)).toBe(false);
  });

  it("T1: allows owning-org 145963795 non-suspended installation and caches allowed for 10 min", async () => {
    const fetchMock = vi.fn().mockImplementation(async () =>
      installationResponse(41001, {
        id: 145963795,
        login: "jikig-ai",
        type: "Organization",
      }),
    );
    vi.stubGlobal("fetch", fetchMock);

    await expect(assertOpsInstallationAllowed(41001)).resolves.toBeUndefined();
    await expect(isOpsInstallationAllowed(41001)).resolves.toBe("allowed");
    expect(fetchMock).toHaveBeenCalledTimes(1);

    // Still cached just before 10-minute TTL
    vi.advanceTimersByTime(10 * 60 * 1000 - 1);
    await expect(assertOpsInstallationAllowed(41001)).resolves.toBeUndefined();
    expect(fetchMock).toHaveBeenCalledTimes(1);

    // Re-fetches once TTL expires
    vi.advanceTimersByTime(2);
    await expect(assertOpsInstallationAllowed(41001)).resolves.toBeUndefined();
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(reportSilentFallback).not.toHaveBeenCalled();
  });

  it("T2: refuses external account, suspended install, and top-level id mismatch with neutral telemetry and 60s cache", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(
        installationResponse(42001, {
          id: 999999999,
          login: "external-org-sentinel",
          type: "Organization",
        }),
      )
      .mockResolvedValueOnce(
        installationResponse(
          42002,
          { id: 145963795, login: "jikig-ai", type: "Organization" },
          "2026-12-23T01:00:00Z",
        ),
      )
      .mockResolvedValueOnce(
        installationResponse(42999, {
          id: 145963795,
          login: "jikig-ai",
          type: "Organization",
        }),
      );
    vi.stubGlobal("fetch", fetchMock);

    for (const id of [42001, 42002, 42003]) {
      let caught: unknown;
      try {
        await assertOpsInstallationAllowed(id);
      } catch (err) {
        caught = err;
      }
      expect(caught).toBeInstanceOf(OpsInstallationNotAllowedError);
      expect(isOpsInstallationNotAllowedError(caught)).toBe(true);
      expect(isInstallationBindingRefusalError(caught)).toBe(true);
      expect((caught as OpsInstallationNotAllowedError).code).toBe(
        "ops_installation_not_allowed",
      );
      expect((caught as Error).message).not.toContain(String(id));
      expect((caught as Error).message).not.toContain("external-org-sentinel");
      expect((caught as Error).message).not.toContain("999999999");
    }

    // Disallowed is cached for 60s
    await expect(assertOpsInstallationAllowed(42001)).rejects.toBeInstanceOf(
      OpsInstallationNotAllowedError,
    );
    expect(fetchMock).toHaveBeenCalledTimes(3);

    vi.advanceTimersByTime(60 * 1000 + 1);
    fetchMock.mockResolvedValueOnce(
      installationResponse(42001, {
        id: 999999999,
        login: "external-org-sentinel",
        type: "Organization",
      }),
    );
    await expect(assertOpsInstallationAllowed(42001)).rejects.toBeInstanceOf(
      OpsInstallationNotAllowedError,
    );
    expect(fetchMock).toHaveBeenCalledTimes(4);

    // 42001 & 42002 are authoritative disallowed; 42003 (id_mismatch) emits
    // neutral installation-parse + ops-installation-binding (uncached unknown).
    const bindingEvents = reportSilentFallback.mock.calls.filter(
      ([, meta]) => meta.op === "ops-installation-binding",
    );
    const parseEvents = reportSilentFallback.mock.calls.filter(
      ([, meta]) => meta.op === "installation-parse",
    );
    expect(bindingEvents).toHaveLength(3);
    expect(parseEvents).toHaveLength(1);
    expect(parseEvents[0][1].tags).toMatchObject({ kind: "ops", reason: "id_mismatch" });
    for (const [errArg, meta] of bindingEvents) {
      expect(errArg).toEqual({
        name: "OpsInstallationNotAllowedError",
        message: "Ops GitHub App installation is not allowed",
      });
      expect(meta).toMatchObject({
        feature: "github-app",
        op: "ops-installation-binding",
        tags: { state: expect.stringMatching(/^(disallowed|unknown)$/), reason: expect.any(String) },
        extra: { state: expect.stringMatching(/^(disallowed|unknown)$/), reason: expect.any(String) },
      });
      expect(meta.extra).not.toHaveProperty("installationId");
      expect(JSON.stringify(meta)).not.toContain("42001");
      expect(JSON.stringify(meta)).not.toContain("999999999");
      expect(JSON.stringify(meta)).not.toContain("external-org-sentinel");
    }
  });

  it("T3a: retries transient 401 with fresh App JWT and 503/network errors with 500ms/1000ms backoff", async () => {
    vi.setSystemTime(new Date("2026-12-23T08:00:00.600Z"));
    const seenIats: number[] = [];
    const fetchMock = vi
      .fn()
      .mockImplementationOnce(async (_url: unknown, init?: RequestInit) => {
        const auth = String((init?.headers as Record<string, string>)?.Authorization ?? "");
        seenIats.push(JSON.parse(Buffer.from(auth.slice(7).split(".")[1], "base64url").toString()).iat);
        return new Response("bad jwt", { status: 401 });
      })
      .mockImplementationOnce(async (_url: unknown, init?: RequestInit) => {
        const auth = String((init?.headers as Record<string, string>)?.Authorization ?? "");
        seenIats.push(JSON.parse(Buffer.from(auth.slice(7).split(".")[1], "base64url").toString()).iat);
        return new Response("upstream", { status: 503 });
      })
      .mockImplementationOnce(async (_url: unknown, init?: RequestInit) => {
        const auth = String((init?.headers as Record<string, string>)?.Authorization ?? "");
        seenIats.push(JSON.parse(Buffer.from(auth.slice(7).split(".")[1], "base64url").toString()).iat);
        return installationResponse(43001, {
          id: 145963795,
          login: "jikig-ai",
          type: "Organization",
        });
      });
    vi.stubGlobal("fetch", fetchMock);

    const promise = assertOpsInstallationAllowed(43001);
    await vi.advanceTimersByTimeAsync(499);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(1);
    expect(fetchMock).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(999);
    expect(fetchMock).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(1);
    await expect(promise).resolves.toBeUndefined();
    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(seenIats[1]).toBeGreaterThan(seenIats[0]);
    expect(seenIats[2]).toBeGreaterThan(seenIats[1]);
  });

  it("T3d: retries transient HTTP 200 body-read errors without poisoning the 60s disallowed cache", async () => {
    const bodyErr = new TypeError("fetch failed");
    const brokenBodyResponse = {
      status: 200,
      json: () => Promise.reject(bodyErr),
      body: null,
    } as unknown as Response;
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(brokenBodyResponse)
      .mockResolvedValueOnce(
        installationResponse(43010, {
          id: 145963795,
          login: "jikig-ai",
          type: "Organization",
        }),
      );
    vi.stubGlobal("fetch", fetchMock);

    const p = assertOpsInstallationAllowed(43010);
    await vi.advanceTimersByTimeAsync(500);
    await expect(p).resolves.toBeUndefined();
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("coalesces concurrent in-flight lookups and leaves account:null uncached", async () => {
    const fetchMock = vi
      .fn()
      .mockImplementationOnce(async () =>
        installationResponse(43011, {
          id: 145963795,
          login: "jikig-ai",
          type: "Organization",
        }),
      )
      .mockResolvedValueOnce(installationResponse(43012, null))
      .mockResolvedValueOnce(
        installationResponse(43012, {
          id: 145963795,
          login: "jikig-ai",
          type: "Organization",
        }),
      );
    vi.stubGlobal("fetch", fetchMock);

    await Promise.all([
      assertOpsInstallationAllowed(43011),
      assertOpsInstallationAllowed(43011),
    ]);
    expect(fetchMock).toHaveBeenCalledTimes(1);

    await expect(isOpsInstallationAllowed(43012)).resolves.toBe("unknown");
    await expect(isOpsInstallationAllowed(43012)).resolves.toBe("allowed");
    expect(fetchMock).toHaveBeenCalledTimes(3);
  });

  it("T3b: retries retryable network errors and throws OpsInstallationNotAllowedError uncached after exhaustion, resetting dedup on allowed", async () => {
    const netErr = new TypeError("fetch failed");
    const fetchMock = vi
      .fn()
      .mockRejectedValueOnce(netErr)
      .mockRejectedValueOnce(netErr)
      .mockRejectedValueOnce(netErr);
    vi.stubGlobal("fetch", fetchMock);

    const p1 = assertOpsInstallationAllowed(43002);
    const c1 = p1.catch((e: unknown) => e);
    await vi.advanceTimersByTimeAsync(500);
    await vi.advanceTimersByTimeAsync(1000);
    expect(await c1).toBeInstanceOf(OpsInstallationNotAllowedError);
    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
    expect(reportSilentFallback.mock.calls[0][1].tags).toMatchObject({
      state: "unknown",
    });

    // Unknown is NOT cached: next call hits fetch immediately and succeeds -> clears dedup
    fetchMock.mockResolvedValueOnce(
      installationResponse(43002, {
        id: 145963795,
        login: "jikig-ai",
        type: "Organization",
      }),
    );
    await expect(assertOpsInstallationAllowed(43002)).resolves.toBeUndefined();
    expect(fetchMock).toHaveBeenCalledTimes(4);

    // After TTL expiry, a later disallowed refusal reports again (dedup was cleared on allowed)
    vi.advanceTimersByTime(10 * 60 * 1000 + 1);
    fetchMock.mockResolvedValueOnce(new Response("not found", { status: 404 }));
    await expect(assertOpsInstallationAllowed(43002)).rejects.toBeInstanceOf(
      OpsInstallationNotAllowedError,
    );
    expect(reportSilentFallback).toHaveBeenCalledTimes(2);
    expect(reportSilentFallback.mock.calls[1][1].tags).toMatchObject({
      state: "disallowed",
      reason: "not_found",
    });
  });

  it("T3c: propagates AppCredentialsMissingError immediately without retry or swallowing", async () => {
    delete process.env.GITHUB_APP_ID;
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);

    await expect(assertOpsInstallationAllowed(43003)).rejects.toBeInstanceOf(
      AppCredentialsMissingError,
    );
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("does not retry 403/302/429 and classifies them as uncached unknown", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(new Response("", { status: 403 }))
      .mockResolvedValueOnce(new Response("", { status: 302 }))
      .mockResolvedValueOnce(new Response("", { status: 429 }));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isOpsInstallationAllowed(43004)).resolves.toBe("unknown");
    await expect(isOpsInstallationAllowed(43004)).resolves.toBe("unknown");
    await expect(isOpsInstallationAllowed(43004)).resolves.toBe("unknown");
    expect(fetchMock).toHaveBeenCalledTimes(3);
  });
});
