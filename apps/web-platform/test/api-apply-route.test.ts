import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

// POST /api/apply — cross-origin Beta Tester application intake (Segment B, #13980, ADR-345).
// Every outcome is a 303 redirect — NEVER JSON and NEVER 403.

const {
  mockInsert,
  mockFrom,
  mockCreateServiceClient,
  mockSubscribeToWaitlist,
  mockSendBetaApplicationOpsNotice,
  mockWarnSilentFallback,
  mockReportSilentFallback,
  mockRejectCsrf,
  mockLogWarn,
  mockLogError,
  mockLogInfo,
} = vi.hoisted(() => {
  const mockInsert = vi.fn();
  const mockFrom = vi.fn(() => ({ insert: mockInsert }));
  return {
    mockInsert,
    mockFrom,
    mockCreateServiceClient: vi.fn(() => ({ from: mockFrom })),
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
  createServiceClient: mockCreateServiceClient,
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
  fields = validFields(),
  rawBody,
  contentType = "application/x-www-form-urlencoded",
  contentLength,
}: {
  origin?: string | null;
  cfConnectingIp?: string | null;
  fields?: Record<string, string>;
  rawBody?: string;
  contentType?: string;
  contentLength?: string;
} = {}): Request {
  const headers = new Headers();
  if (contentType) headers.set("content-type", contentType);
  if (origin !== null) headers.set("origin", origin);
  if (cfConnectingIp !== null) headers.set("cf-connecting-ip", cfConnectingIp);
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
    mockInsert.mockResolvedValue({ error: null });
    mockSubscribeToWaitlist.mockResolvedValue({ ok: true });
    mockSendBetaApplicationOpsNotice.mockResolvedValue({ ok: true });
  });

  afterEach(() => {
    env.NODE_ENV = origNodeEnv;
  });

  test("valid application → 303 received, lower-cased email inserted, ops notice awaited, no Buttondown when opt-in unchecked", async () => {
    const { POST } = await importRoute();
    const res = await POST(makeFormRequest());
    await assertRedirect(res, RECEIVED_URL);

    expect(mockFrom).toHaveBeenCalledWith("beta_applications");
    expect(mockInsert).toHaveBeenCalledTimes(1);
    const inserted = mockInsert.mock.calls[0][0] as Record<string, unknown>;
    expect(inserted.email).toBe("founder@invoicely.example");
    expect(inserted.product_name).toBe("Invoicely");
    expect(inserted.stage).toBe("early_paying");
    expect(inserted.mrr_band).toBe("up_to_10k");
    expect(inserted.team_size_band).toBe("2_3");
    expect(inserted.github_ownership).toBe("yes");
    expect(inserted.hosting).toBe("hetzner");
    expect(inserted.trigger).toBe("freelancer_or_cofounder_left");
    // Regulated-data column must NEVER be stored.
    expect(inserted).not.toHaveProperty("regulated_data");
    // No IP or user agent stored.
    expect(inserted).not.toHaveProperty("ip_address");
    expect(inserted).not.toHaveProperty("user_agent");

    expect(mockSubscribeToWaitlist).not.toHaveBeenCalled();
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
    expect(mockRejectCsrf).not.toHaveBeenCalled();
  });

  test("valid application with opt-in ticked → Buttondown called with lower-cased email, tag beta-applicant, and no ip_address", async () => {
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
      { tag: "beta-applicant" },
    );
    expect(mockSendBetaApplicationOpsNotice).toHaveBeenCalledTimes(1);
  });

  test("honeypot filled (even with every other field invalid) → 303 received, zero insert, zero Buttondown, zero notice", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: {
          url: "https://spam.example",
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

  test("rate limit on cf-connecting-ip: 6th request in window → 303 error with no insert", async () => {
    const { POST } = await importRoute();
    for (let i = 0; i < 5; i++) {
      const okRes = await POST(makeFormRequest({ cfConnectingIp: "203.0.113.99" }));
      await assertRedirect(okRes, RECEIVED_URL);
    }
    mockInsert.mockClear();
    const throttled = await POST(makeFormRequest({ cfConnectingIp: "203.0.113.99" }));
    await assertRedirect(throttled, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockRejectCsrf).not.toHaveBeenCalled();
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

  test("regulated_data='yes' WITH opt-in ticked → 303 not-a-fit, Buttondown with regulated-waitlist only, zero insert, zero PII logs", async () => {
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
      { tag: "regulated-waitlist" },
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
    // 8 KiB cap is breached on chunk #3 (12 KiB); reader cancels well before chunk 10.
    expect(chunksServed).toBeLessThanOrEqual(4);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("non-string field (File in multipart form) → 303 error with no insert", async () => {
    const { POST } = await importRoute();
    const form = new FormData();
    for (const [k, v] of Object.entries(validFields())) {
      form.append(k, v);
    }
    form.set("product_name", new File(["hello"], "evil.txt", { type: "text/plain" }));

    const req = new Request("https://app.soleur.ai/api/apply", {
      method: "POST",
      headers: {
        origin: SOLEUR_ORIGIN,
        "cf-connecting-ip": "203.0.113.51",
      },
      body: form,
    });

    const res = await POST(req);
    await assertRedirect(res, ERROR_URL);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("repeated key in form body → 303 error with no insert", async () => {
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
    expect(mockInsert).not.toHaveBeenCalled();
  });

  test("invalid allow-list value or missing required field → 303 error", async () => {
    const { POST } = await importRoute();
    const invalidCases: Array<Record<string, string>> = [
      { stage: "not_in_allowlist" },
      { mrr_band: "one_billion" },
      { team_size_band: "999" },
      { github_ownership: "maybe" },
      { hosting: "my_basement" },
      { regulated_data: "unknown" },
      { trigger: "unknown_trigger" },
      { trigger: "something_else", trigger_other: "   " },
      { trigger: "something_else", trigger_other: "x".repeat(501) },
      { product_name: "" },
      { email: "not-an-email" },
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

  test("trigger='something_else' with valid trigger_other → 303 received and stored", async () => {
    const { POST } = await importRoute();
    const res = await POST(
      makeFormRequest({
        fields: validFields({
          trigger: "something_else",
          trigger_other: "Investor asked for technical due diligence before seed round",
        }),
      }),
    );
    await assertRedirect(res, RECEIVED_URL);
    expect(mockInsert).toHaveBeenCalledTimes(1);
    const inserted = mockInsert.mock.calls[0][0] as Record<string, unknown>;
    expect(inserted.trigger).toBe("something_else");
    expect(inserted.trigger_other).toBe(
      "Investor asked for technical due diligence before seed round",
    );
  });

  test("forced Supabase insert error → 303 error and Sentry event carries error code only, never email", async () => {
    mockInsert.mockResolvedValue({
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
    const serialized = JSON.stringify({
      errMessage: errArg instanceof Error ? errArg.message : String(errArg),
      meta: metaArg,
    });
    expect(serialized).toContain("23505");
    expect(serialized).not.toContain("founder@invoicely.example");
    expect(mockSendBetaApplicationOpsNotice).not.toHaveBeenCalled();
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

  test("scrubSentryEvent strips email and trigger_other free text from message, extra, and request body", () => {
    const freeText = "Our freelance CTO vanished before our seed raise";
    const email = "secret-founder@acme-saas.example";
    const rawEvent = {
      message: `Application error for ${email}`,
      extra: {
        trigger_other: freeText,
        email,
      },
      request: {
        url: "https://app.soleur.ai/api/apply?foo=bar",
        query_string: "email=secret-founder@acme-saas.example",
        data: `email=${encodeURIComponent(email)}&trigger_other=${encodeURIComponent(freeText)}`,
      },
    };

    const scrubbed = scrubSentryEvent(rawEvent);
    const serialized = JSON.stringify(scrubbed);
    expect(serialized).not.toContain(email);
    expect(serialized).not.toContain(freeText);
  });
});
