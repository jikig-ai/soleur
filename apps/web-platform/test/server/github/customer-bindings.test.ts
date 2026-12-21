import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import {
  InstallationNotBoundError,
  isInstallationNotBoundError,
} from "@/server/github/installation-errors";
import {
  DOGFOOD_ACCOUNT_IDS,
  _resetCustomerBindingStateForTesting,
  assertCustomerInstallationBound,
  filterBoundInstallationIds,
  isCustomerInstallationBound,
} from "@/server/github/customer-bindings";

const { mockReportSilentFallback } = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const PRIVATE_KEY = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const ENV_NAMES = [
  "GITHUB_APP_ID",
  "GITHUB_APP_PRIVATE_KEY",
  "CUSTOMER_GITHUB_APP_ID",
  "CUSTOMER_GITHUB_APP_PRIVATE_KEY",
] as const;
const ORIGINAL_ENV = Object.fromEntries(
  ENV_NAMES.map((name) => [name, process.env[name]]),
);

function installationResponse(
  status: number,
  body: unknown = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function boundBody(accountId: number = DOGFOOD_ACCOUNT_IDS[0]) {
  return {
    account: { id: accountId, login: "synthetic", type: "Organization" },
    suspended_at: null,
  };
}

describe("customer installation bindings", () => {
  beforeEach(() => {
    _resetCustomerBindingStateForTesting();
    mockReportSilentFallback.mockReset();
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-18T00:00:00Z"));
    for (const name of ENV_NAMES) delete process.env[name];
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = PRIVATE_KEY;
  });

  afterEach(() => {
    _resetCustomerBindingStateForTesting();
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    for (const name of ENV_NAMES) {
      const val = ORIGINAL_ENV[name];
      if (val === undefined) delete process.env[name];
      else process.env[name] = val;
    }
  });

  it("pins exactly the existing dogfood account and no env/file/json binding source", () => {
    expect(DOGFOOD_ACCOUNT_IDS).toEqual([145963795]);
    const source = readFileSync(
      new URL("../../../server/github/customer-bindings.ts", import.meta.url),
      "utf8",
    );
    expect(source).not.toMatch(/process\.env/);
    expect(source).not.toMatch(/from ["']node:fs|from ["']fs|require\(["']fs/);
    expect(source).not.toMatch(/\.json["']/);
  });

  it("classifies bound, unbound, and unknown responses fail-closed", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody()))
      .mockResolvedValueOnce(installationResponse(200, boundBody(999)))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(
        installationResponse(200, { ...boundBody(), suspended_at: "2026-12-18T00:00:00Z" }),
      )
      .mockResolvedValueOnce(installationResponse(500))
      .mockResolvedValueOnce(installationResponse(403))
      .mockRejectedValueOnce(new Error("network"));

    vi.stubGlobal("fetch", fetchMock);
    await expect(isCustomerInstallationBound(1)).resolves.toBe("bound");
    await expect(isCustomerInstallationBound(2)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(3)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(4)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(5)).resolves.toBe("unknown");
    await expect(isCustomerInstallationBound(6)).resolves.toBe("unknown");
    await expect(isCustomerInstallationBound(7)).resolves.toBe("unknown");
  });

  it("caches a malformed success as unbound for 60 seconds, then re-fetches", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValue(installationResponse(200, { unexpected: true }));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(303)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(303)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(1);

    vi.advanceTimersByTime(60 * 1000 + 1);
    await expect(isCustomerInstallationBound(303)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("mirrors installation-parse when 200 returns account: null and sends redirect: manual", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValue(installationResponse(200, { account: null, suspended_at: null }));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(304)).resolves.toBe("unbound");
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-app",
        op: "installation-parse",
        extra: { installationId: 304 },
      }),
    );
    const [, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    expect(init.redirect).toBe("manual");
  });

  it("coalesces concurrent lookups for the same installationId without caching unknown", async () => {
    let resolveFirst!: (res: Response) => void;
    const fetchMock = vi
      .fn()
      .mockImplementationOnce(
        () =>
          new Promise<Response>((resolve) => {
            resolveFirst = resolve;
          }),
      )
      .mockResolvedValueOnce(installationResponse(200, boundBody()));
    vi.stubGlobal("fetch", fetchMock);

    const p1 = isCustomerInstallationBound(305);
    const p2 = isCustomerInstallationBound(305);
    resolveFirst(installationResponse(500));
    await expect(Promise.all([p1, p2])).resolves.toEqual(["unknown", "unknown"]);
    expect(fetchMock).toHaveBeenCalledTimes(1);

    // Unknown was NOT cached, so the next call re-fetches and succeeds.
    await expect(isCustomerInstallationBound(305)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("filters unbound and unknown installations and mirrors each refusal", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(200, boundBody()))
      .mockResolvedValueOnce(installationResponse(500));
    vi.stubGlobal("fetch", fetchMock);

    await expect(filterBoundInstallationIds([410, 411, 412])).resolves.toEqual([411]);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(2);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ name: "InstallationNotBoundError" }),
      expect.objectContaining({
        op: "customer-installation-not-bound",
        extra: { installationId: 410, state: "unbound" },
      }),
    );
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ name: "InstallationNotBoundError" }),
      expect.objectContaining({
        op: "customer-installation-not-bound",
        extra: { installationId: 412, state: "unknown" },
      }),
    );
  });

  it("uses only a customer JWT for the installation lookup", async () => {
    const fetchMock = vi.fn().mockResolvedValue(installationResponse(200, boundBody()));
    vi.stubGlobal("fetch", fetchMock);

    await isCustomerInstallationBound(102);

    const [, init] = fetchMock.mock.calls[0] as [string, RequestInit];
    const authorization = new Headers(init.headers).get("authorization");
    expect(authorization).toMatch(/^Bearer /);
    const jwt = authorization?.slice("Bearer ".length) ?? "";
    const payload = JSON.parse(
      Buffer.from(jwt.split(".")[1], "base64url").toString("utf8"),
    ) as { iss?: string };
    expect(payload.iss).toBe("2002");
  });

  it("caches bound for 10 minutes", async () => {
    const fetchMock = vi.fn().mockImplementation(async () =>
      installationResponse(200, boundBody()),
    );
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(202)).resolves.toBe("bound");
    await expect(isCustomerInstallationBound(202)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(1);

    vi.advanceTimersByTime(10 * 60 * 1000 + 1);
    await expect(isCustomerInstallationBound(202)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("keeps cross-key expiry independent without eviction or refresh", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody()))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(200, boundBody()));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(1001)).resolves.toBe("bound");
    await expect(isCustomerInstallationBound(1002)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(2);

    vi.advanceTimersByTime(30 * 1000);
    await expect(isCustomerInstallationBound(1001)).resolves.toBe("bound");
    await expect(isCustomerInstallationBound(1002)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(2);

    vi.advanceTimersByTime(31 * 1000);
    await expect(isCustomerInstallationBound(1002)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(3);
    await expect(isCustomerInstallationBound(1001)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(3);

    // The bound key still expires from its original write, not from any later
    // cross-key lookup: a refresh at 61s would incorrectly survive this read.
    vi.advanceTimersByTime(9 * 60 * 1000);
    await expect(isCustomerInstallationBound(1001)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(4);
  });

  it("caches unbound for at most 60 seconds", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(200, boundBody()));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(252)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(252)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(1);

    vi.advanceTimersByTime(60 * 1000 + 1);
    await expect(isCustomerInstallationBound(252)).resolves.toBe("bound");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("never caches unknown", async () => {
    const fetchMock = vi.fn().mockResolvedValue(installationResponse(500));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(302)).resolves.toBe("unknown");
    await expect(isCustomerInstallationBound(302)).resolves.toBe("unknown");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("refuses unbound and unknown with the typed installation error", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(500));
    vi.stubGlobal("fetch", fetchMock);

    const unbound = assertCustomerInstallationBound(401);
    await expect(unbound).rejects.toBeInstanceOf(InstallationNotBoundError);
    await expect(unbound).rejects.toMatchObject({ code: "installation_not_bound" });
    await expect(assertCustomerInstallationBound(402)).rejects.toBeInstanceOf(
      InstallationNotBoundError,
    );
    expect(isInstallationNotBoundError(new InstallationNotBoundError(401))).toBe(true);
    expect(isInstallationNotBoundError(new Error("other"))).toBe(false);
  });
});
