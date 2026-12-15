import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

// POST /api/apply — cross-origin Beta Tester application intake (Segment B, #13980, ADR-345).
// Every outcome is a 303 redirect — NEVER JSON and NEVER 403.

const {
  mockAbortSignal,
  mockInsert,
  mockFrom,
  mockGetServiceClient,
  mockSubscribeToWaitlist,
  mockSendBetaApplicationOpsNotice,
  mockWarnSilentFallback,
  mockReportSilentFallback,
  mockRejectCsrf,
  mockLogWarn,
  mockLogError,
  mockLogInfo,
} = vi.hoisted(() => {
  const mockAbortSignal = vi.fn();
  const mockInsert = vi.fn((_row: Record<string, unknown>) => ({
    abortSignal: mockAbortSignal,
  }));
  const mockFrom = vi.fn((_table: string) => ({ insert: mockInsert }));
  return {
    mockAbortSignal,
    mockInsert,
    mockFrom,
    mockGetServiceClient: vi.fn(() => ({ from: mockFrom })),
    mockSubscribeToWaitlist: vi.fn(),
    mockSendBetaApplicationOpsNotice: vi.fn(),
    mockWarnSilentFallback: vi.fn(),
    mockReportSilentFallback: vi.fn(),
    mockRejectCsrf: vi.fn(),
    mockLogWarn: vi.fn(),
    mockLogError: vi.fn(),
    mockLogInfo: vi.fn(),
  };
});

vi.mock("@/lib/supabase/service", () => ({
  getServiceClient: mockGetServiceClient,
}));

vi.mock("@/app/api/waitlist/waitlist", () => ({
  subscribeToWaitlist: mockSubscribeToWaitlist,
}));

vi.mock("@/server/ops-notice", () => ({
  sendBetaApplicationOpsNotice: mockSendBetaApplicationOpsNotice,
}));

vi.mock("@/server/observability", () => ({
  warnSilentFallback: mockWarnSilentFallback,
  reportSilentFallback: mockReportSilentFallback,
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, warn: mockLogWarn, error: mockLogError },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    debug: vi.fn(),
    error: mockLogError,
  }),
}));

vi.mock("@/lib/auth/validate-origin", async () => {
  const actual = await vi.importActual<typeof import("@/lib/auth/validate-origin")>(
    "@/lib/auth/validate-origin",
  );
  return {
    ...actual,
    rejectCsrf: mockRejectCsrf,
  };
});

import { scrubSentryEvent } from "@/server/sentry-scrub";

const SOLEUR_ORIGIN = "https://soleur.ai";
const RECEIVED_URL = "https://soleur.ai/apply/received/";
const NOT_A_FIT_URL = "https://soleur.ai/apply/not-a-fit/";
const ERROR_URL = "https://soleur.ai/apply/error/";

function validFields(overrides: Record<string, string> = {}): Record<string, string> {
  return {
    product_name: "Invoicely",
    product_url: "https://invoicely.example",
    stage: "early_paying",
    mrr_band: "up_to_10k",
    team_size_band: "2_3",
    has_developer: "no",
    github_ownership: "yes",
    hosting: "hetzner",
    regulated_data: "no",
    trigger: "freelancer_or_cofounder_left",
    trigger_other: "",
    launch_date: "2027-02-01",
    email: "Founder@Invoicely.Example",
    ...overrides,
  };
}

function makeFormRequest({
  origin = SOLEUR_ORIGIN,
  cfConnectingIp = "203.0.113.42",
  forwardedFor,
  fields = validFields(),
  rawBody,
  contentType = "application/x-www-form-urlencoded",
  contentLength,
}: {
  origin?: string | null;
  cfConnectingIp?: string | null;
  forwardedFor?: string;
  fields?: Record<string, string>;
  rawBody?: string;
  contentType?: string;
  contentLength?: string;
} = {}): Request {
  const headers = new Headers();
  if (contentType) headers.set("content-type", contentType);
  if (origin !== null) headers.set("origin", origin);
  if (cfConnectingIp !== null) headers.set("cf-connecting-ip", cfConnectingIp);
  if (forwardedFor) headers.set("x-forwarded-for", forwardedFor);
  if (contentLength !== undefined) headers.set("content-length", contentLength);

  const body =
    rawBody !== undefined ? rawBody : new URLSearchParams(fields).toString();

  return new Request("https://app.soleur.ai/api/apply", {
    method: "POST",
    headers,
    body,
  });
}

async function assertRedirect(res: Response, expectedLocation: string): Promise<void> {
  expect(res.status).toBe(303);
  expect(res.status).not.toBe(403);
  expect(res.headers.get("location")).toBe(expectedLocation);
  const ct = res.headers.get("content-type") ?? "";
  expect(ct).not.toContain("application/json");
  const text = await res.text();
  expect(text).toBe("");
}

async function importRoute() {
  return await import("@/app/api/apply/route");
}

describe("POST /api/apply", () => {
  const env = process.env as Record<string, string | undefined>;
  const origNodeEnv = env.NODE_ENV;

  beforeEach(() => {
    vi.clearAllMocks();
    vi.resetModules();
    env.NODE_ENV = "production";
    mockAbortSignal.mockResolvedValue({ error: null });
    mockSubscribeToWaitlist.mockResolvedValue({ ok: true });
    mockSendBetaApplicationOpsNotice.mockResolvedValue({ ok: true });
  });

  afterEach(() => {
    env.NODE_ENV = origNodeEnv;
  });

  test("route module exports POST only (GET answers 405; cq-nextjs-route-files-http-only-exports)", async () => {
    const mod = await importRoute();
    expect(Object.keys(mod)).toEqual(["POST"]);
  });

  test("valid application → 303 received, lower-cased email inserted with abortSignal, ops notice genuinely awaited, no Buttondown when opt-in unchecked", async () => {
    let resolveNotice!: (v: { ok: true }) => void;
    const noticePromise = new Promise<{ ok: true }>((resolve) => {
      resolveNotice = resolve;
    });
    mockSendBetaApplicationOpsNotice.mockReturnValue(noticePromise);

    const { POST } = await importRoute();
    let settled = false;
    const responsePromise = POST(makeFormRequest()).then((r) => {
      settled = true;
      return r;
    });

    // Wait a macrotask to prove POST does not resolve before ops notice finishes.
    await new Promise((r) => setTimeout(r, 20));
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
    expect(settled).toBe(false);

    resolveNotice({ ok: true });
    const res = await responsePromise;
    await assertRedirect(res, RECEIVED_URL);

    expect(mockFrom).toHaveBeenCalledWith("beta_applications");
    expect(mockInsert).toHaveBeenCalledTimes(1);
    expect(mockAbortSignal).toHaveBeenCalledWith(expect.any(AbortSignal));
    const inserted = mockInsert.mock.calls[0][0] as Record<string, unknown>;
    expect(inserted.email).toBe("founder@invoicely.example");
    expect(inserted.product_name).toBe("Invoicely");
    expect(inserted.stage).toBe("early_paying");
    expect(inserted.mrr_band).toBe("up_to_10k");
    expect(inserted.team_size_band).toBe("2_3");
    expect(inserted.github_ownership).toBe("yes");
    expect(inserted.hosting).toBe("hetzner");
    expect(inserted.trigger).toBe("freelancer_or_cofounder_left");
    expect(inserted.trigger_other).toBeNull();
    expect(inserted).not.toHaveProperty("regulated_data");
    expect(inserted).not.toHaveProperty("ip_address");
    expect(inserted).not.toHaveProperty("user_agent");

    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockRejectCsrf).not.toHaveBeenCalled();
  });

  test("valid multipart/form-data submission succeeds (positive control for multipart File/duplicate tests)", async () => {
    const { POST } = await importRoute();
    const form = new FormData();
    for (const [k, v] of Object.entries(validFields())) {
      form.append(k, v);
    }
    const req = new Request("https://app.soleur.ai/api/apply", {
      method: "POST",
      headers: {
        origin: SOLEUR_ORIGIN,
        "cf-connecting-ip": "203.0.113.43",
      },
      body: form,
    });
    const res = await POST(req);
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
  });

  test("valid application with opt-in ticked → Buttondown called with lower-cased email, tag beta-applicant, and omitIp: true", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({ beta_updates_opt_in: "on" }),
      }),
    );
    await assertRedirect(res, RECEIVED_URL);

    expect(mockInsert).toHaveBeenCalledTimes(1);
    expect(mockSubscribeToWaitlist).toHaveBeenCalledTimes(1);
    expect(mockSubscribeToWaitlist).toHaveBeenCalledWith(
      "founder@invoicely.example",
      undefined,
      { tag: "beta-applicant", omitIp: true },
    );
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
  });

  test("Buttondown opt-in failure on eligible application → still 303 received, ops notice runs, PII-free warnSilentFallback", async () => {
    mockSubscribeToWaitlist.mockRejectedValue(
      new Error("Buttondown subscribe failed: 400"),
    );
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({
          beta_updates_opt_in: "on",
          email: "eligible-fail@invoicely.example",
        }),
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const meta = mockWarnSilentFallback.mock.calls[0][1] as Record<string, unknown>;
    expect(meta.feature).toBe("beta-apply");
    expect(meta.op).toBe("buttondown");
    expect(meta.extra).toEqual({ code: "buttondown_400" });
    expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain(
      "eligible-fail@invoicely.example",
    );
  });

  test("honeypot filled (even with every other field invalid) → 303 received, zero insert, zero Buttondown, zero notice", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: {
          sol_b7k2: "https://spam.example",
          product_name: "",
          stage: "invalid_stage",
          email: "not-an-email",
          beta_updates_opt_in: "on",
        },
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
    expect(mockRejectCsrf).not.toHaveBeenCalled();

    // A password manager filling the honeypot would drop a real application, so every
    // trip is visible: one throttled warning, null first arg (#8629), no extra, no value.
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, meta] = mockWarnSilentFallback.mock.calls[0] as [unknown, Record<string, unknown>];
    expect(errArg).toBeNull();
    expect(meta.feature).toBe("beta-apply");
    expect(meta.op).toBe("honeypot");
    expect(meta.extra).toBeUndefined();
    expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain("spam.example");
  });

  test.each([
    ["missing Origin", null],
    ["null Origin", "null"],
    ["foreign Origin", "https://evil.example"],
  ])("%s → 303 error, warnSilentFallback({reason:'origin'}) only, rejectCsrf never called", async (_label, origin) => {
    const { POST } = await importRoute();
    const res = await POST(makeFormRequest({ origin }));
    await assertRedirect(res, ERROR_URL);

    expect(mockRejectCsrf).not.toHaveBeenCalled();
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const meta = mockWarnSilentFallback.mock.calls[0][1] as Record<string, unknown>;
    expect(meta.feature).toBe("beta-apply");
    expect(meta.op).toBe("origin");
    expect(meta.extra).toEqual({ reason: "origin" });
    expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain("founder@invoicely.example");
  });

  test("origin-rejection Sentry warnings are throttled per cf-connecting-ip to prevent flood amplification", async () => {
    const { POST } = await importRoute();
    for (let i = 0; i < 8; i++) {
      const res = await POST(
        makeFormRequest({
          origin: "https://evil.example",
          cfConnectingIp: "203.0.113.88",
        }),
      );
      await assertRedirect(res, ERROR_URL);
    }
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(5);
  });

  test("rate limit on cf-connecting-ip: 6th request in window → 303 error with zero insert and zero logs; rotating x-forwarded-for cannot bypass", async () => {
    const { POST } = await importRoute();
    for (let i = 0; i < 5; i++) {
      const okRes = await POST(
        makeFormRequest({
          cfConnectingIp: "203.0.113.99",
          forwardedFor: `198.51.100.${i + 1}`,
        }),
      );
      await assertRedirect(okRes, RECEIVED_URL);
    }
    mockInsert.mockClear();
    mockWarnSilentFallback.mockClear();
    mockReportSilentFallback.mockClear();
    mockLogInfo.mockClear();
    mockLogWarn.mockClear();
    mockLogError.mockClear();

    const throttled = await POST(
      makeFormRequest({
        cfConnectingIp: "203.0.113.99",
        forwardedFor: "198.51.100.250",
      }),
    );
    await assertRedirect(throttled, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockRejectCsrf).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLogInfo).not.toHaveBeenCalled();
    expect(mockLogWarn).not.toHaveBeenCalled();
    expect(mockLogError).not.toHaveBeenCalled();
  });

  test("regulated_data='yes' without opt-in → 303 not-a-fit, zero insert, zero Buttondown, zero notice, zero log/Sentry with email", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({
          regulated_data: "yes",
          email: "regulated-founder@health.example",
        }),
      }),
    );
    await assertRedirect(res, NOT_A_FIT_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();

    const allCalls = JSON.stringify([
      mockWarnSilentFallback.mock.calls,
      mockReportSilentFallback.mock.calls,
      mockLogInfo.mock.calls,
      mockLogWarn.mock.calls,
      mockLogError.mock.calls,
    ]);
    expect(allCalls).not.toContain("regulated-founder@health.example");
  });

  test("regulated_data='yes' WITH opt-in ticked → 303 not-a-fit, Buttondown with regulated-waitlist & omitIp: true, zero insert, zero PII logs", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({
          regulated_data: "yes",
          beta_updates_opt_in: "on",
          email: "Regulated@Fintech.Example",
        }),
      }),
    );
    await assertRedirect(res, NOT_A_FIT_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).toHaveBeenCalledTimes(1);
    expect(mockSubscribeToWaitlist).toHaveBeenCalledWith(
      "regulated@fintech.example",
      undefined,
      { tag: "regulated-waitlist", omitIp: true },
    );

    const allCalls = JSON.stringify([
      mockWarnSilentFallback.mock.calls,
      mockReportSilentFallback.mock.calls,
      mockLogInfo.mock.calls,
      mockLogWarn.mock.calls,
      mockLogError.mock.calls,
    ]);
    expect(allCalls).not.toContain("regulated@fintech.example");
  });

  test("regulated_data='yes' WITH opt-in failure → still 303 not-a-fit, zero insert, PII-free warnSilentFallback", async () => {
    mockSubscribeToWaitlist.mockRejectedValue(
      new Error("Buttondown subscribe failed: 503"),
    );
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({
          regulated_data: "yes",
          beta_updates_opt_in: "on",
          email: "reg-fail@fintech.example",
        }),
      }),
    );
    await assertRedirect(res, NOT_A_FIT_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const serialized = JSON.stringify(mockWarnSilentFallback.mock.calls);
    expect(serialized).toContain("buttondown_503");
    expect(serialized).not.toContain("reg-fail@fintech.example");
  });

  test("body over content-length cap → 303 error without reading the request body", async () => {
    const { POST } = await importRoute();
    const pull = vi.fn(() => {
      throw new Error("body should not be read when content-length exceeds cap");
    });
    const stream = new ReadableStream({ pull }, { highWaterMark: 0 });
    const req = new Request("https://app.soleur.ai/api/apply", {
      method: "POST",
      headers: {
        origin: SOLEUR_ORIGIN,
        "cf-connecting-ip": "203.0.113.50",
        "content-type": "application/x-www-form-urlencoded",
        "content-length": "999999",
      },
      body: stream,
      // @ts-expect-error -- Node fetch Request requires duplex for ReadableStream
      duplex: "half",
    });

    const res = await POST(req);
    await assertRedirect(res, ERROR_URL);
    expect(req.bodyUsed).toBe(false);
    expect(pull).not.toHaveBeenCalled();
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("streaming body exceeding cap without content-length → 303 error without reading remaining chunks", async () => {
    const { POST } = await importRoute();
    let chunksServed = 0;
    const chunk = new Uint8Array(4096).fill(0x61); // 4 KiB
    const stream = new ReadableStream(
      {
        pull(controller) {
          chunksServed += 1;
          if (chunksServed <= 10) {
            controller.enqueue(chunk);
          } else {
            controller.close();
          }
        },
      },
      { highWaterMark: 0 },
    );
    const req = new Request("https://app.soleur.ai/api/apply", {
      method: "POST",
      headers: {
        origin: SOLEUR_ORIGIN,
        "cf-connecting-ip": "203.0.113.53",
        "content-type": "application/x-www-form-urlencoded",
      },
      body: stream,
      // @ts-expect-error -- Node fetch Request requires duplex for ReadableStream
      duplex: "half",
    });

    const res = await POST(req);
    await assertRedirect(res, ERROR_URL);
    expect(chunksServed).toBeLessThanOrEqual(4);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("non-string field (File in multipart form) and repeated multipart key → 303 error with no insert", async () => {
    const { POST } = await importRoute();

    const fileForm = new FormData();
    for (const [k, v] of Object.entries(validFields())) {
      fileForm.append(k, v);
    }
    fileForm.set("product_name", new File(["hello"], "evil.txt", { type: "text/plain" }));
    const fileRes = await POST(
      new Request("https://app.soleur.ai/api/apply", {
        method: "POST",
        headers: {
          origin: SOLEUR_ORIGIN,
          "cf-connecting-ip": "203.0.113.51",
        },
        body: fileForm,
      }),
    );
    await assertRedirect(fileRes, ERROR_URL);

    const dupForm = new FormData();
    for (const [k, v] of Object.entries(validFields())) {
      dupForm.append(k, v);
    }
    dupForm.append("stage", "pre_launch");
    const dupRes = await POST(
      new Request("https://app.soleur.ai/api/apply", {
        method: "POST",
        headers: {
          origin: SOLEUR_ORIGIN,
          "cf-connecting-ip": "203.0.113.54",
        },
        body: dupForm,
      }),
    );
    await assertRedirect(dupRes, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("repeated key in urlencoded form body and unsupported content-type → 303 error with no insert", async () => {
    const { POST } = await importRoute();
    const params = new URLSearchParams(validFields());
    params.append("stage", "pre_launch");
    const res = await POST(
      makeFormRequest({
        rawBody: params.toString(),
        cfConnectingIp: "203.0.113.52",
      }),
    );
    await assertRedirect(res, ERROR_URL);

    const jsonRes = await POST(
      makeFormRequest({
        contentType: "application/json",
        rawBody: JSON.stringify(validFields()),
        cfConnectingIp: "203.0.113.55",
      }),
    );
    await assertRedirect(jsonRes, ERROR_URL);

    const spoofCtRes = await POST(
      makeFormRequest({
        contentType: "text/plain; x=application/x-www-form-urlencoded",
        cfConnectingIp: "203.0.113.56",
      }),
    );
    await assertRedirect(spoofCtRes, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("invalid allow-list value, unknown field, NUL byte, dangerous URL scheme, or over-length field → 303 error", async () => {
    const { POST } = await importRoute();
    const invalidCases: Array<Record<string, string>> = [
      { stage: "not_in_allowlist" },
      { mrr_band: "one_billion" },
      { team_size_band: "999" },
      { has_developer: "maybe" },
      { github_ownership: "maybe" },
      { hosting: "my_basement" },
      { regulated_data: "unknown" },
      { trigger: "unknown_trigger" },
      { trigger: "something_else", trigger_other: "   " },
      { trigger: "something_else", trigger_other: "x".repeat(501) },
      { product_name: "" },
      { product_name: "x".repeat(121) },
      { product_url: "https://" + "a".repeat(250) + ".co" },
      { product_url: "javascript:alert(1)" },
      { launch_date: "x".repeat(41) },
      { email: "not-an-email" },
      { email: "a@" + "b".repeat(250) + ".co" },
      { email: "a@b..c" },
      { product_name: "Bad\u0000Name" },
      { trigger: "something_else", trigger_other: "has\u0000nul" },
      { beta_updates_opt_in: "invalid_checkbox" },
      { unexpected_extra_field: "foo" },
    ];
    for (const [idx, overrides] of invalidCases.entries()) {
      const res = await POST(
        makeFormRequest({
          fields: validFields(overrides),
          cfConnectingIp: `203.0.113.${60 + idx}`,
        }),
      );
      await assertRedirect(res, ERROR_URL);
    }
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test.each<[string, Record<string, string>, { reason: string; field?: string }]>([
    ["enum value off the allow-list", { stage: "not_in_allowlist" }, { reason: "not_allowed", field: "stage" }],
    ["required field empty", { product_name: "" }, { reason: "required", field: "product_name" }],
    ["over-length field", { product_name: "x".repeat(121) }, { reason: "too_long", field: "product_name" }],
    ["dangerous URL scheme", { product_url: "javascript:alert(1)" }, { reason: "dangerous_scheme", field: "product_url" }],
    ["malformed email", { email: "not-an-email" }, { reason: "invalid_email", field: "email" }],
    ["NUL byte", { product_name: "Bad\u0000Name" }, { reason: "nul_byte", field: "product_name" }],
    ["conditional field blank", { trigger: "something_else", trigger_other: "   " }, { reason: "required_when", field: "trigger_other" }],
    ["unknown field (name never echoed)", { unexpected_extra_field: "foo" }, { reason: "unknown_field" }],
  ])("validation failure (%s) → 303 error and one warnSilentFallback(null, op=validate) carrying field NAME + reason only", async (_label, overrides, expected) => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({ ...overrides, email: overrides.email ?? "validate-pii@invoicely.example" }),
        cfConnectingIp: "203.0.113.120",
      }),
    );
    await assertRedirect(res, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, meta] = mockWarnSilentFallback.mock.calls[0] as [unknown, Record<string, unknown>];
    expect(errArg).toBeNull();
    expect(meta.feature).toBe("beta-apply");
    expect(meta.op).toBe("validate");
    expect(meta.extra).toEqual(expected);
    const serialized = JSON.stringify(mockWarnSilentFallback.mock.calls);
    expect(serialized).not.toContain("validate-pii@invoicely.example");
    expect(serialized).not.toContain("unexpected_extra_field");
    for (const value of Object.values(overrides)) {
      if (value.trim().length > 3) expect(serialized).not.toContain(value);
    }
  });

  test("parse failure (unsupported content-type, repeated key) → 303 error and warnSilentFallback(null, op=validate) with reason only", async () => {
    const { POST } = await importRoute();
    const jsonRes = await POST(
      makeFormRequest({
        contentType: "application/json",
        rawBody: JSON.stringify(validFields()),
        cfConnectingIp: "203.0.113.121",
      }),
    );
    await assertRedirect(jsonRes, ERROR_URL);
    const params = new URLSearchParams(validFields());
    params.append("stage", "pre_launch");
    const dupRes = await POST(
      makeFormRequest({ rawBody: params.toString(), cfConnectingIp: "203.0.113.122" }),
    );
    await assertRedirect(dupRes, ERROR_URL);

    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(2);
    const metas = mockWarnSilentFallback.mock.calls.map((c) => {
      expect(c[0]).toBeNull();
      return c[1] as Record<string, unknown>;
    });
    expect(metas.map((m) => [m.feature, m.op, m.extra])).toEqual([
      ["beta-apply", "validate", { reason: "content_type" }],
      ["beta-apply", "validate", { reason: "duplicate_field" }],
    ]);
    expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain("founder@invoicely.example");
  });

  test("validation-rejection Sentry warnings are throttled per cf-connecting-ip", async () => {
    const { POST } = await importRoute();
    for (let i = 0; i < 8; i++) {
      const res = await POST(
        makeFormRequest({
          fields: validFields({ stage: "not_in_allowlist" }),
          cfConnectingIp: "203.0.113.123",
        }),
      );
      await assertRedirect(res, ERROR_URL);
    }
    expect(mockWarnSilentFallback.mock.calls.length).toBeLessThanOrEqual(5);
  });

  test("trigger='something_else' normalizes CRLF so 500-char multi-line textarea fits, while trigger_other is nulled for other triggers", async () => {
    const { POST } = await importRoute();
    // 10 lines of 49 'a's separated by 9 '\r\n' = 499 normalized chars (508 raw chars with \r\n).
    const crlfPayload = Array.from({ length: 10 }, () => "a".repeat(49)).join("\r\n");
    expect(crlfPayload.length).toBe(508);

    const res = await POST(
      makeFormRequest({
        fields: validFields({
          trigger: "something_else",
          trigger_other: crlfPayload,
        }),
        cfConnectingIp: "203.0.113.101",
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
    const inserted = mockInsert.mock.calls[0][0] as Record<string, unknown>;
    expect(inserted.trigger).toBe("something_else");
    expect((inserted.trigger_other as string).length).toBe(499);
    expect(inserted.trigger_other).not.toContain("\r");

    // Non-something_else trigger nulls out any stray trigger_other text.
    mockInsert.mockClear();
    const resOther = await POST(
      makeFormRequest({
        fields: validFields({
          trigger: "launch_date",
          trigger_other: "should be discarded",
        }),
        cfConnectingIp: "203.0.113.102",
      }),
    );
    await assertRedirect(resOther, RECEIVED_URL);
    const insertedOther = mockInsert.mock.calls[0][0] as Record<string, unknown>;
    expect(insertedOther.trigger_other).toBeNull();
  });

  test("forced Supabase insert error → 303 error and reportSilentFallback(null, ...) carries error code only, never email", async () => {
    mockAbortSignal.mockResolvedValue({
      error: {
        code: "23505",
        message: "duplicate key value violates constraint for founder@invoicely.example",
        details: "Key (email)=(founder@invoicely.example) already exists.",
      },
    });
    const { POST } = await importRoute();
    const res = await POST(makeFormRequest());
    await assertRedirect(res, ERROR_URL);

    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, metaArg] = mockReportSilentFallback.mock.calls[0];
    // #8629: must pass `null` so pino mirrorToSentry does not pre-capture and strip tags.
    expect(errArg).toBeNull();
    const serialized = JSON.stringify(metaArg);
    expect(serialized).toContain("23505");
    expect(serialized).toContain("beta-apply");
    expect(serialized).toContain("insert");
    expect(serialized).not.toContain("founder@invoicely.example");
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
  });

  test("Supabase insert throwing an exception → 303 error and reportSilentFallback(null, ...) with code only", async () => {
    const err = new Error("connection timeout for founder@invoicely.example");
    err.name = "TimeoutError";
    mockAbortSignal.mockRejectedValue(err);

    const { POST } = await importRoute();
    const res = await POST(makeFormRequest());
    await assertRedirect(res, ERROR_URL);

    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, metaArg] = mockReportSilentFallback.mock.calls[0];
    expect(errArg).toBeNull();
    expect(metaArg).toMatchObject({
      feature: "beta-apply",
      op: "insert",
      extra: { code: "TimeoutError" },
    });
    expect(JSON.stringify(metaArg)).not.toContain("founder@invoicely.example");
  });

  test("ops notice failure still answers 303 received and reports code only via warnSilentFallback", async () => {
    mockSendBetaApplicationOpsNotice.mockResolvedValue({
      ok: false,
      code: "resend_500",
    });
    const { POST } = await importRoute();
    const res = await POST(makeFormRequest());
    await assertRedirect(res, RECEIVED_URL);

    expect(mockInsert).toHaveBeenCalledTimes(1);
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const serialized = JSON.stringify(mockWarnSilentFallback.mock.calls);
    expect(serialized).toContain("resend_500");
    expect(serialized).not.toContain("founder@invoicely.example");
  });

  test("development mode allows http://localhost:8080 origin via DEV_APPLY_EXTRA_ORIGINS", async () => {
    env.NODE_ENV = "development";
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        origin: "http://localhost:8080",
        cfConnectingIp: "203.0.113.105",
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
  });

  test("scrubSentryEvent strips email, trigger_other/triggerOther, query_string, and request.data (non-vacuous)", () => {
    const freeText = "Our freelance CTO vanished before our seed raise";
    const email = "secret-founder@acme-saas.example";
    const encodedData = `email=${encodeURIComponent(email)}&trigger_other=${encodeURIComponent(freeText)}`;
    const rawEvent = {
      message: `Application error for ${email}`,
      extra: {
        trigger_other: freeText,
        triggerOther: freeText,
        email,
      },
      request: {
        url: "https://app.soleur.ai/api/apply?foo=bar",
        query_string: "email=secret-founder@acme-saas.example",
        data: encodedData,
      },
    };

    const scrubbed = scrubSentryEvent(rawEvent) as {
      message: string;
      extra: Record<string, unknown>;
      request: { url: string; query_string?: unknown; data?: unknown };
    };
    expect(scrubbed.request.data).toBeUndefined();
    expect(scrubbed.request.query_string).toBeUndefined();
    expect(scrubbed.extra.trigger_other).toBe("[Redacted]");
    expect(scrubbed.extra.triggerOther).toBe("[Redacted]");
    expect(scrubbed.extra.email).toBe("[Redacted]");

    const serialized = JSON.stringify(scrubbed);
    expect(serialized).not.toContain(email);
    expect(serialized).not.toContain("acme-saas");
    expect(serialized).not.toContain(freeText);
    expect(serialized).not.toContain(encodeURIComponent(freeText));
  });

  // --- #14090 PR 1: early regulated_data === "yes" short-circuit & dual-accept honeypot ---

  test("#14090 T1: regulated_data='yes' with ONLY regulated_data (other 11 fields omitted) → 303 not-a-fit, zero insert, zero Buttondown, zero notice, zero logs", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: { regulated_data: "yes" },
        cfConnectingIp: "203.0.113.201",
      }),
    );
    await assertRedirect(res, NOT_A_FIT_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLogInfo).not.toHaveBeenCalled();
    expect(mockLogWarn).not.toHaveBeenCalled();
    expect(mockLogError).not.toHaveBeenCalled();
  });

  test("#14090 T2: regulated_data='yes' + opt-in + valid email (other 11 fields omitted) → 303 not-a-fit, Buttondown regulated-waitlist with omitIp: true, zero insert", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: {
          regulated_data: "yes",
          beta_updates_opt_in: "yes",
          email: "Reg@Health.Example",
        },
        cfConnectingIp: "203.0.113.202",
      }),
    );
    await assertRedirect(res, NOT_A_FIT_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).toHaveBeenCalledTimes(1);
    expect(mockSubscribeToWaitlist).toHaveBeenCalledWith(
      "reg@health.example",
      undefined,
      { tag: "regulated-waitlist", omitIp: true },
    );
  });

  test.each([
    ["omitted email key", undefined, "required"],
    ["missing email", "", "required"],
    ["malformed email", "not-an-email", "invalid_email"],
  ])(
    "#14090 T3: regulated_data='yes' + opt-in + %s → 303 error with PII-free op='validate' field='email' warn",
    async (_label, badEmail, expectedReason) => {
      const { POST } = await importRoute();
      const fields: Record<string, string> = {
        regulated_data: "yes",
        beta_updates_opt_in: "yes",
      };
      if (badEmail !== undefined) fields.email = badEmail;
      const res = await POST(
        makeFormRequest({
          fields,
          cfConnectingIp: "203.0.113.203",
        }),
      );
      await assertRedirect(res, ERROR_URL);
      expect(mockInsert).not.toHaveBeenCalled();
      expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
      expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
      const [errArg, meta] = mockWarnSilentFallback.mock.calls[0] as [
        unknown,
        Record<string, unknown>,
      ];
      expect(errArg).toBeNull();
      expect(meta).toMatchObject({
        feature: "beta-apply",
        op: "validate",
        extra: { reason: expectedReason, field: "email" },
      });
      expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain(
        "not-an-email",
      );
    },
  );

  test("#14090 T3b: regulated_data='yes' + invalid beta_updates_opt_in → 303 error, op='validate', field='beta_updates_opt_in'", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: {
          regulated_data: "yes",
          beta_updates_opt_in: "bogus",
          email: "reg@health.example",
        },
        cfConnectingIp: "203.0.113.204",
      }),
    );
    await assertRedirect(res, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, meta] = mockWarnSilentFallback.mock.calls[0] as [
      unknown,
      Record<string, unknown>,
    ];
    expect(errArg).toBeNull();
    expect(meta).toMatchObject({
      feature: "beta-apply",
      op: "validate",
      extra: { reason: "not_allowed", field: "beta_updates_opt_in" },
    });
    expect(JSON.stringify(mockWarnSilentFallback.mock.calls)).not.toContain(
      "reg@health.example",
    );
  });

  test("#14090 T4: regulated_data='yes' + opt-in + filled new honeypot sol_b7k2 → 303 received, zero Buttondown, op='honeypot' (honeypot precedes regulated branch)", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: {
          regulated_data: "yes",
          beta_updates_opt_in: "yes",
          email: "bot@spam.example",
          sol_b7k2: "https://bot.example",
        },
        cfConnectingIp: "203.0.113.205",
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    const [errArg, meta] = mockWarnSilentFallback.mock.calls[0] as [
      unknown,
      Record<string, unknown>,
    ];
    expect(errArg).toBeNull();
    expect(meta).toMatchObject({
      feature: "beta-apply",
      op: "honeypot",
    });
    const serialized = JSON.stringify(mockWarnSilentFallback.mock.calls);
    expect(serialized).not.toContain("bot@spam.example");
    expect(serialized).not.toContain("https://bot.example");
  });

  test("#14090 PR1 dual-accept: empty sol_b7k2 accepted without unknown_field on valid application", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({ sol_b7k2: "" }),
        cfConnectingIp: "203.0.113.206",
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
  });

  test("#14090 R1: regulated_data='yes' + unknown field OR NUL byte → 303 error before regulated short-circuit", async () => {
    const { POST } = await importRoute();
    const resUnknown = await POST(
      makeFormRequest({
        fields: {
          regulated_data: "yes",
          unexpected_extra_field: "x",
        },
        cfConnectingIp: "203.0.113.207",
      }),
    );
    await assertRedirect(resUnknown, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "beta-apply",
        op: "validate",
        extra: { reason: "unknown_field" },
      }),
    );

    mockWarnSilentFallback.mockClear();
    const resNul = await POST(
      makeFormRequest({
        fields: {
          regulated_data: "yes",
          email: "bad\u0000@health.example",
        },
        cfConnectingIp: "203.0.113.208",
      }),
    );
    await assertRedirect(resNul, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "beta-apply",
        op: "validate",
        extra: { reason: "nul_byte", field: "email" },
      }),
    );
  });

  test.each([
    ["empty retired url", ""],
    ["autofilled retired url", "https://autofilled.example"],
  ])(
    "#14090 T5: stale-tab %s with valid application → 303 received, 1 insert, zero honeypot/unknown_field warn",
    async (_label, urlValue) => {
      const { POST } = await importRoute();
      const res = await POST(
        makeFormRequest({
          fields: validFields({ url: urlValue }),
          cfConnectingIp: "203.0.113.209",
        }),
      );
      await assertRedirect(res, RECEIVED_URL);
      expect(mockInsert).toHaveBeenCalledTimes(1);
      expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
      expect(mockWarnSilentFallback).not.toHaveBeenCalled();
    },
  );
});
