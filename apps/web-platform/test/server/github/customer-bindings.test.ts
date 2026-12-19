import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import {
  InstallationNotBoundError,
  isInstallationNotBoundError,
} from "@/server/github/installation-errors";
import {
  DOGFOOD_ACCOUNT_IDS,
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
const ORIGINAL_ID = process.env.CUSTOMER_GITHUB_APP_ID;
const ORIGINAL_KEY = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;

function installationResponse(
  status: number,
  body: unknown = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function boundBody(accountId = 145963795) {
  return {
    account: { id: accountId, login: "synthetic", type: "Organization" },
    suspended_at: null,
  };
}

describe("customer installation bindings", () => {
  beforeEach(() => {
    mockReportSilentFallback.mockReset();
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-18T00:00:00Z"));
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = PRIVATE_KEY;
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    if (ORIGINAL_ID === undefined) delete process.env.CUSTOMER_GITHUB_APP_ID;
    else process.env.CUSTOMER_GITHUB_APP_ID = ORIGINAL_ID;
    if (ORIGINAL_KEY === undefined) delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
    else process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = ORIGINAL_KEY;
  });

  it("pins exactly the existing dogfood account and no env/file binding source", () => {
    expect(DOGFOOD_ACCOUNT_IDS).toEqual([145963795]);
    const source = readFileSync(
      new URL("../../../server/github/customer-bindings.ts", import.meta.url),
      "utf8",
    );
    expect(source).not.toMatch(/process\.env/);
    expect(source).not.toMatch(/from ["']node:fs|from ["']fs|require\(["']fs/);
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

  it("treats a malformed success payload as unbound and caches that refusal", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValue(installationResponse(200, { unexpected: true }));
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(303)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(303)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(1);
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
