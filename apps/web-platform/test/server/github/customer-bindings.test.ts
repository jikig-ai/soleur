import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { stripComments } from "../../helpers/strip-comments";
import committedGateARecords from "@/server/github/gate-a-binding-records.json";
import {
  InstallationNotBoundError,
  isInstallationNotBoundError,
} from "@/server/github/installation-errors";
import {
  DOGFOOD_ACCOUNT_IDS,
  GATE_A_CUSTOMER_BINDING_RECORD_IDS,
  _resetCustomerBindingStateForTesting,
  assertCustomerInstallationBound,
  filterBoundInstallationIds,
  getAllowedCustomerAccountSnapshot,
  isAllowedCustomerInstallationAccount,
  isCustomerInstallationBound,
  parseGateABindings,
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
  "CUSTOMER_GITHUB_APP_BINDINGS",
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

function boundBody(
  installationId: number,
  accountId: number = DOGFOOD_ACCOUNT_IDS[0],
) {
  return {
    id: installationId,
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

  it("pins DOGFOOD_ACCOUNT_IDS, reviewed JSON import, and single env read (R1)", () => {
    expect(DOGFOOD_ACCOUNT_IDS).toEqual([145963795]);
    expect(GATE_A_CUSTOMER_BINDING_RECORD_IDS).toEqual(committedGateARecords);
    const rawSource = readFileSync(
      new URL("../../../server/github/customer-bindings.ts", import.meta.url),
      "utf8",
    );
    const code = stripComments(rawSource, "customer-bindings.ts");
    expect(code).not.toMatch(/from\s+["'](?:node:)?fs|require\(\s*["'](?:node:)?fs/);
    expect(code).not.toMatch(/process\[\s*["']env["']\s*\]|process\.env\[/);
    const totalEnvRefs = code.match(/\bprocess\.env\b/g) ?? [];
    const allowedEnvRefs =
      code.match(/\bprocess\.env\.CUSTOMER_GITHUB_APP_BINDINGS\b/g) ?? [];
    expect(totalEnvRefs.length).toBeGreaterThanOrEqual(1);
    expect(totalEnvRefs.length).toBe(allowedEnvRefs.length);

    const jsonLiterals = [...code.matchAll(/["']([^"']*\.json)["']/g)].map(
      (m) => m[1],
    );
    expect(jsonLiterals).toEqual(["./gate-a-binding-records.json"]);
    expect(code).not.toMatch(/\bisAllowedCustomerAccountId\b/);
  });

  it("classifies bound, unbound, and unknown responses fail-closed", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody(1)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(2, 999)))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(
        installationResponse(200, {
          ...boundBody(4),
          suspended_at: "2026-12-18T00:00:00Z",
        }),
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

  it("T6: refuses missing/mismatched top-level id or invalid account.id as unbound and mirrors installation-parse", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(
        installationResponse(200, boundBody(999999, DOGFOOD_ACCOUNT_IDS[0])),
      )
      .mockResolvedValueOnce(
        installationResponse(200, {
          account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "synthetic", type: "Organization" },
          suspended_at: null,
        }),
      )
      .mockResolvedValueOnce(
        installationResponse(200, boundBody(880003, 0)),
      );
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(880001)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(880002)).resolves.toBe("unbound");
    await expect(isCustomerInstallationBound(880003)).resolves.toBe("unbound");
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(3);
    const expectedReasons: ReadonlyArray<
      [number, "id_mismatch" | "schema_invalid"]
    > = [
      [880001, "id_mismatch"],
      [880002, "schema_invalid"],
      [880003, "schema_invalid"],
    ];
    for (const [id, reason] of expectedReasons) {
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "github-app",
          op: "installation-parse",
          tags: { reason },
          extra: { installationId: id, reason },
        }),
      );
    }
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
      .mockResolvedValue(
        installationResponse(200, { id: 304, account: null, suspended_at: null }),
      );
    vi.stubGlobal("fetch", fetchMock);

    await expect(isCustomerInstallationBound(304)).resolves.toBe("unbound");
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-app",
        op: "installation-parse",
        tags: { reason: "account_null" },
        extra: { installationId: 304, reason: "account_null" },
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
      .mockResolvedValueOnce(installationResponse(200, boundBody(305)));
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
      .mockResolvedValueOnce(installationResponse(200, boundBody(411)))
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
    const fetchMock = vi
      .fn()
      .mockResolvedValue(installationResponse(200, boundBody(102)));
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
      installationResponse(200, boundBody(202)),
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
      .mockResolvedValueOnce(installationResponse(200, boundBody(1001)))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(404))
      .mockResolvedValueOnce(installationResponse(200, boundBody(1001)));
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
      .mockResolvedValueOnce(installationResponse(200, boundBody(252)));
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

  it("T4: emits customer-bindings-config Sentry alert even on dogfood-only traffic when env is corrupt, while keeping dogfood active", () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "{corrupt-json-secret-770999";

    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 1)).toBe(true);
    // Memoized: second call does not re-emit for the same env string.
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 2)).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, optsArg] = mockReportSilentFallback.mock.calls[0] as [
      unknown,
      Record<string, unknown>,
    ];
    expect(errArg).not.toBeInstanceOf(Error);
    expect(errArg).toEqual(
      expect.objectContaining({ name: "CustomerBindingsConfigError" }),
    );
    expect(optsArg).toEqual(
      expect.objectContaining({
        feature: "github-app",
        op: "customer-bindings-config",
        tags: { reason: "invalid_json" },
        fingerprint: ["github-app", "customer-bindings-config", "invalid_json"],
        extra: { reason: "invalid_json" },
      }),
    );
    expect(JSON.stringify(mockReportSilentFallback.mock.calls)).not.toContain(
      "770999",
    );
  });

  it("emits zero Sentry events on clean empty baseline (unset or whitespace env + empty committed list)", () => {
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 1)).toBe(true);
    expect(isAllowedCustomerInstallationAccount(770001, 880001)).toBe(false);
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "   ";
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 1)).toBe(true);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("rejects non-positive or non-safe-integer accountId/installationId fail-closed and short-circuits lookup without fetch", async () => {
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 0)).toBe(false);
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], -1)).toBe(false);
    expect(isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 1.5)).toBe(false);
    expect(
      isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 9007199254740992),
    ).toBe(false);
    expect(isAllowedCustomerInstallationAccount(0, 1)).toBe(false);

    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    for (const badId of [0, -1, 1.5, 9007199254740992]) {
      await expect(isCustomerInstallationBound(badId)).resolves.toBe("unknown");
    }
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe("parseGateABindings pure parser matrix (F2–F3)", () => {
  it("handles unset/empty env with 0 warnings on empty committed list and env_missing on non-empty committed list", () => {
    const empty = parseGateABindings(undefined, []);
    expect(empty.byAccountId.size).toBe(0);
    expect(empty.warnings).toEqual([]);

    const missing = parseGateABindings("  ", ["DPA-2026-001"]);
    expect(missing.byAccountId.size).toBe(0);
    expect(missing.warnings).toHaveLength(1);
    expect(missing.warnings[0].reason).toBe("env_missing");
    expect(missing.warnings[0].extra).toEqual({
      reason: "env_missing",
      committedCount: 1,
    });
  });

  it("fails closed on oversized env (> 65536 chars), including whitespace-only payloads", () => {
    const huge = `{"DPA-2026-001":"${"a".repeat(65_537)}"}`;
    const res = parseGateABindings(huge, ["DPA-2026-001"]);
    expect(res.byAccountId.size).toBe(0);
    expect(res.warnings.map((w) => w.reason)).toEqual(["env_too_large"]);

    const hugeWhitespace = " ".repeat(65_537);
    const resWs = parseGateABindings(hugeWhitespace, []);
    expect(resWs.byAccountId.size).toBe(0);
    expect(resWs.warnings.map((w) => w.reason)).toEqual(["env_too_large"]);
  });

  it.each([
    ["invalid JSON", "{bad", "invalid_json"],
    ["array root", "[]", "invalid_root_type"],
    ["null root", "null", "invalid_root_type"],
    ["string root", '"x"', "invalid_root_type"],
    ["number root", "42", "invalid_root_type"],
    ["literal __proto__", '{"__proto__":{"account_id":770001}}', "forbidden_key"],
    [
      "Unicode-escaped __proto__",
      '{"\\u005f\\u005fproto\\u005f\\u005f":{"account_id":770001}}',
      "forbidden_key",
    ],
    ["constructor key", '{"constructor":{"account_id":770001}}', "forbidden_key"],
    ["prototype key", '{"prototype":{"account_id":770001}}', "forbidden_key"],
    [
      "nested __proto__ inside array",
      '{"DPA-2026-001":{"account_id":770001},"X":[{"__proto__":1}]}',
      "forbidden_key",
    ],
    [
      "literal duplicate top-level key",
      '{"DPA-2026-001":{"account_id":770001},"DPA-2026-001":{"account_id":770002}}',
      "duplicate_json_key",
    ],
    [
      "Unicode-escaped duplicate top-level key",
      '{"DPA-2026-001":{"account_id":770001},"\\u0044PA-2026-001":{"account_id":770002}}',
      "duplicate_json_key",
    ],
    [
      "nested duplicate account_id key",
      '{"DPA-2026-001":{"account_id":770001,"account_id":770002}}',
      "duplicate_json_key",
    ],
    [
      "nested duplicate inside array object",
      '{"DPA-2026-001":{"account_id":770001},"X":[{"k":1,"k":2}]}',
      "duplicate_json_key",
    ],
    [
      "surrogate-pair duplicate key",
      '{"\\ud83d\\ude00":1,"\\ud83d\\ude00":2}',
      "duplicate_json_key",
    ],
  ])("T4: rejects %s whole-Gate-A fail-closed (%s)", (_label, raw, expectedReason) => {
    const res = parseGateABindings(raw, ["DPA-2026-001"]);
    expect(res.byAccountId.size).toBe(0);
    expect(res.warnings.map((w) => w.reason)).toEqual([expectedReason]);
  });

  it("handles tricky valid JSON strings (trailing escaped backslash, delimiters) and empty {}", () => {
    const emptyObj = parseGateABindings("{}", []);
    expect(emptyObj.byAccountId.size).toBe(0);
    expect(emptyObj.warnings).toEqual([]);

    const tricky = parseGateABindings(
      '{"DPA-2026-001":{"account_id":770001},"DPA-UNCOMMITTED":{"note":"__proto__","k":"k","arr":["__proto__","__proto__"],"slash":"foo\\\\","chars":":,{}[]\\"\\\\"}}',
      ["DPA-2026-001"],
    );
    expect(tricky.byAccountId.get(770001)).toEqual({});
    expect(tricky.warnings.map((w) => w.reason)).toEqual([
      "uncommitted_doppler_keys",
    ]);
    expect(tricky.warnings[0].extra).toEqual({
      reason: "uncommitted_doppler_keys",
      count: 1,
    });
  });

  it("T3/T5: isolates missing or invalid committed entries (account_id & installation_id) and malformed uncommitted entries while emitting independent dual warnings", () => {
    const res = parseGateABindings(
      JSON.stringify({
        "DPA-2026-001": { account_id: 770001 },
        "DPA-2026-002": { account_id: 770002, extra: true },
        "DPA-2026-003": { account_id: 1.5 },
        "DPA-2026-004": { account_id: 0 },
        "DPA-2026-005": { account_id: -7 },
        "DPA-2026-006": { account_id: "770006" },
        "DPA-2026-007": { account_id: 9007199254740992 },
        "DPA-2026-008": { account_id: 770008, installation_id: 0 },
        "DPA-2026-009": { account_id: 770009, installation_id: -1 },
        "DPA-2026-010": { account_id: 770010, installation_id: 1.5 },
        "DPA-2026-011": { account_id: 770011, installation_id: "880001" },
        "DPA-2026-012": { account_id: 770012, installation_id: 9007199254740992 },
        "DPA-2026-013": { account_id: 770013, installation_id: null },
        "DPA-2026-999": { notValidAtAll: true },
      }),
      [
        "DPA-2026-001",
        "DPA-2026-002",
        "DPA-2026-003",
        "DPA-2026-004",
        "DPA-2026-005",
        "DPA-2026-006",
        "DPA-2026-007",
        "DPA-2026-008",
        "DPA-2026-009",
        "DPA-2026-010",
        "DPA-2026-011",
        "DPA-2026-012",
        "DPA-2026-013",
        "DPA-2026-MISSING",
      ],
    );

    expect(res.byAccountId.size).toBe(1);
    expect(res.byAccountId.get(770001)).toEqual({});
    expect(res.warnings.map((w) => w.reason)).toEqual([
      "uncommitted_doppler_keys",
      "invalid_or_missing_entries",
    ]);
    expect(res.warnings[0].extra).toEqual({
      reason: "uncommitted_doppler_keys",
      count: 1,
    });
    expect(res.warnings[1].extra).toEqual({
      reason: "invalid_or_missing_entries",
      missingCount: 1,
      invalidCount: 12,
    });
    const serialized = JSON.stringify(res.warnings);
    expect(serialized).not.toContain("DPA-2026");
    expect(serialized).not.toContain("770001");
  });

  it("T4: fails entire Gate-A map closed on dogfood, duplicate account_id, or duplicate installation_id collision", () => {
    const dogfood = parseGateABindings(
      JSON.stringify({
        "DPA-2026-001": { account_id: 770001 },
        "DPA-2026-002": { account_id: DOGFOOD_ACCOUNT_IDS[0] },
      }),
      ["DPA-2026-001", "DPA-2026-002"],
    );
    expect(dogfood.byAccountId.size).toBe(0);
    expect(dogfood.warnings.map((w) => w.reason)).toEqual([
      "dogfood_account_collision",
    ]);

    const dupAccount = parseGateABindings(
      JSON.stringify({
        "DPA-2026-001": { account_id: 770001, installation_id: 880001 },
        "DPA-2026-002": { account_id: 770001, installation_id: 880002 },
      }),
      ["DPA-2026-001", "DPA-2026-002"],
    );
    expect(dupAccount.byAccountId.size).toBe(0);
    expect(dupAccount.warnings.map((w) => w.reason)).toEqual([
      "duplicate_account_id",
    ]);

    const dupInstall = parseGateABindings(
      JSON.stringify({
        "DPA-2026-001": { account_id: 770001, installation_id: 880001 },
        "DPA-2026-002": { account_id: 770002, installation_id: 880001 },
      }),
      ["DPA-2026-001", "DPA-2026-002"],
    );
    expect(dupInstall.byAccountId.size).toBe(0);
    expect(dupInstall.warnings.map((w) => w.reason)).toEqual([
      "duplicate_installation_id",
    ]);
  });
});

describe("Gate-A runtime integration with mocked committed records (T1–T3, Guard 2 Row 7)", () => {
  beforeEach(() => {
    mockReportSilentFallback.mockReset();
    for (const name of ENV_NAMES) delete process.env[name];
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = PRIVATE_KEY;
  });

  afterEach(() => {
    vi.doUnmock("@/server/github/gate-a-binding-records.json");
    vi.resetModules();
    vi.unstubAllGlobals();
    for (const name of ENV_NAMES) {
      const val = ORIGINAL_ENV[name];
      if (val === undefined) delete process.env[name];
      else process.env[name] = val;
    }
  });

  async function loadWithRecords(records: unknown) {
    vi.resetModules();
    vi.doMock("@/server/github/gate-a-binding-records.json", () => ({
      default: records,
    }));
    return import("@/server/github/customer-bindings");
  }

  it("T1: unpinned Gate-A record survives reinstall across distinct installation IDs", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
      "DPA-2026-001": { account_id: 770001 },
    });
    const mod = await loadWithRecords(["DPA-2026-001"]);
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody(880001, 770001)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(880002, 770001)));
    vi.stubGlobal("fetch", fetchMock);

    await expect(mod.isCustomerInstallationBound(880001)).resolves.toBe("bound");
    await expect(mod.isCustomerInstallationBound(880002)).resolves.toBe("bound");
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("T2/Guard 2 Row 7: pinned Gate-A record admits matching installation_id and refuses mismatched installation_id", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
      "DPA-2026-001": { account_id: 770001 },
      "DPA-2026-002": { account_id: 770002, installation_id: 880001 },
      "DPA-2026-999": { account_id: 770999 },
    });
    const mod = await loadWithRecords(["DPA-2026-001", "DPA-2026-002"]);
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody(880001, 770002)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(880002, 770002)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(880009, 770001)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(880999, 770999)));
    vi.stubGlobal("fetch", fetchMock);

    await expect(mod.isCustomerInstallationBound(880001)).resolves.toBe("bound");
    await expect(mod.isCustomerInstallationBound(880002)).resolves.toBe("unbound");
    await expect(mod.isCustomerInstallationBound(880009)).resolves.toBe("bound");
    await expect(mod.isCustomerInstallationBound(880999)).resolves.toBe("unbound");

    let caught: unknown;
    try {
      await mod.assertCustomerInstallationBound(880002);
    } catch (err) {
      caught = err;
    }
    expect(isInstallationNotBoundError(caught)).toBe(true);

    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ name: "CustomerBindingsConfigError" }),
      expect.objectContaining({
        feature: "github-app",
        op: "customer-bindings-config",
        tags: { reason: "uncommitted_doppler_keys" },
        fingerprint: [
          "github-app",
          "customer-bindings-config",
          "uncommitted_doppler_keys",
        ],
        extra: { reason: "uncommitted_doppler_keys", count: 1 },
      }),
    );
    expect(JSON.stringify(mockReportSilentFallback.mock.calls)).not.toContain(
      "DPA-2026-999",
    );
  });

  it("clears installation binding cache when CUSTOMER_GITHUB_APP_BINDINGS changes", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
      "DPA-2026-001": { account_id: 770001 },
    });
    const mod = await loadWithRecords(["DPA-2026-001"]);
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(installationResponse(200, boundBody(880001, 770001)))
      .mockResolvedValueOnce(installationResponse(200, boundBody(880001, 770001)));
    vi.stubGlobal("fetch", fetchMock);

    await expect(mod.isCustomerInstallationBound(880001)).resolves.toBe("bound");
    // Rotate env to remove account 770001; cache must clear instead of serving stale "bound".
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "{}";
    await expect(mod.isCustomerInstallationBound(880001)).resolves.toBe("unbound");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("R1: never throws at module load even when CUSTOMER_GITHUB_APP_BINDINGS is malformed", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "{broken";
    const mod = await loadWithRecords(["DPA-2026-001"]);
    expect(mod.isAllowedCustomerInstallationAccount(DOGFOOD_ACCOUNT_IDS[0], 1)).toBe(
      true,
    );
    expect(mod.isAllowedCustomerInstallationAccount(770001, 880001)).toBe(false);
  });

  it.each([
    ["pure numeric ID", ["145963795"], /Invalid Gate-A binding record ID/],
    ["prototype key", ["constructor"], /Invalid Gate-A binding record ID/],
    [
      "case-insensitive duplicate",
      ["DPA-2026-001", "dpa-2026-001"],
      /Duplicate Gate-A binding record ID/,
    ],
  ])(
    "AC1: rejects invalid committed gate-a-binding-records.json (%s)",
    async (_label, badRecords, expectedMessage) => {
      await expect(loadWithRecords(badRecords)).rejects.toThrow(expectedMessage);
    },
  );

  it("getAllowedCustomerAccountSnapshot returns dogfood baseline when Gate-A records are empty", () => {
    const snapshot = getAllowedCustomerAccountSnapshot();
    expect([...snapshot.accountIds]).toEqual([145963795]);
    expect(snapshot.configDegraded).toBe(false);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("getAllowedCustomerAccountSnapshot merges valid Gate-A records and ignores uncommitted_doppler_keys as non-degrading", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
      "DPA-2026-001": { account_id: 770001 },
      "DPA-2026-999": { account_id: 770999 },
    });
    const mod = await loadWithRecords(["DPA-2026-001"]);
    const snapshot = mod.getAllowedCustomerAccountSnapshot();
    expect([...snapshot.accountIds].sort((a, b) => a - b)).toEqual([
      770001,
      145963795,
    ]);
    expect(snapshot.configDegraded).toBe(false);
  });

  it("getAllowedCustomerAccountSnapshot flags configDegraded on malformed JSON, missing env, or collision while preserving dogfood", async () => {
    process.env.CUSTOMER_GITHUB_APP_BINDINGS = "{bad-json";
    const modMalformed = await loadWithRecords(["DPA-2026-001"]);
    const snapMalformed = modMalformed.getAllowedCustomerAccountSnapshot();
    expect([...snapMalformed.accountIds]).toEqual([145963795]);
    expect(snapMalformed.configDegraded).toBe(true);

    delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    const modMissing = await loadWithRecords(["DPA-2026-001"]);
    const snapMissing = modMissing.getAllowedCustomerAccountSnapshot();
    expect([...snapMissing.accountIds]).toEqual([145963795]);
    expect(snapMissing.configDegraded).toBe(true);

    process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
      "DPA-2026-001": { account_id: DOGFOOD_ACCOUNT_IDS[0] },
    });
    const modCollision = await loadWithRecords(["DPA-2026-001"]);
    const snapCollision = modCollision.getAllowedCustomerAccountSnapshot();
    expect([...snapCollision.accountIds]).toEqual([145963795]);
    expect(snapCollision.configDegraded).toBe(true);
  });
});
