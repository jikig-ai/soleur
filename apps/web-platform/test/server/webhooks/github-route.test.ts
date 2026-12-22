import { createHmac } from "node:crypto";
import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockCreateHmac,
  mockCreateServiceClient,
  mockInsert,
  mockDeleteEq,
  mockResolveFounder,
  mockLogger,
  mockInngestSend,
  mockSendInngestWithRetry,
  mockIsGranted,
  mockSentryCaptureMessage,
  mockSentryCaptureException,
  mockReportSilentFallback,
  mockGithubApiGet,
  mockAssertCustomerInstallationBound,
  mockIsCustomerInstallationBound,
  mockIsDraftPrCiRun,
  mockIsReconcilablePush,
} = vi.hoisted(() => ({
  mockCreateHmac: vi.fn(),
  mockCreateServiceClient: vi.fn(),
  mockInsert: vi.fn(),
  mockDeleteEq: vi.fn(),
  mockResolveFounder: vi.fn(),
  mockLogger: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
  mockInngestSend: vi.fn(),
  mockSendInngestWithRetry: vi.fn(),
  mockIsGranted: vi.fn(),
  mockSentryCaptureMessage: vi.fn(),
  mockSentryCaptureException: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockGithubApiGet: vi.fn(),
  mockAssertCustomerInstallationBound: vi.fn(),
  mockIsCustomerInstallationBound: vi.fn(),
  mockIsDraftPrCiRun: vi.fn(),
  mockIsReconcilablePush: vi.fn(),
}));

vi.mock("node:crypto", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:crypto")>();
  mockCreateHmac.mockImplementation(actual.createHmac);
  return {
    ...actual,
    createHmac: mockCreateHmac,
    default: { ...actual, createHmac: mockCreateHmac },
  };
});

vi.mock("@/lib/supabase/server", () => ({
  createServiceClient: mockCreateServiceClient,
}));
vi.mock("@/server/resolve-founder-for-installation", () => ({
  resolveSoloFounderForInstallation: mockResolveFounder,
}));
vi.mock("@/server/logger", () => ({
  default: mockLogger,
  createChildLogger: () => mockLogger,
}));
vi.mock("@/server/inngest/client", () => ({
  inngest: { send: mockInngestSend },
}));
vi.mock("@/server/inngest/send-with-retry", () => ({
  sendInngestWithRetry: mockSendInngestWithRetry,
}));
vi.mock("@/server/scope-grants/is-granted", () => ({
  isGranted: mockIsGranted,
}));
vi.mock("@sentry/nextjs", () => ({
  captureMessage: mockSentryCaptureMessage,
  captureException: mockSentryCaptureException,
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));
vi.mock("@/server/github-api", () => ({
  githubApiGet: mockGithubApiGet,
}));
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
  isCustomerInstallationBound: mockIsCustomerInstallationBound,
}));
vi.mock("@/server/webhook-draft-ci-run", () => ({
  isDraftPrCiRun: mockIsDraftPrCiRun,
}));
vi.mock("@/server/webhook-push-reconcilable", () => ({
  isReconcilablePush: mockIsReconcilablePush,
}));
vi.mock("@/server/session-sync", () => ({
  WORKSPACE_RECONCILE_REQUESTED_EVENT: "workspace/reconcile.requested",
  WORKSPACE_RECONCILE_SCHEMA_V: 1,
}));

import * as githubRoute from "@/app/api/webhooks/github/route";

const POST = githubRoute.POST;
const SECRET = "synthesized-ops-webhook-secret";
const CUSTOMER_SECRET = "synthesized-customer-webhook-secret";
const MAX_BODY_BYTES = 1_048_576;
const URL = "https://example.com/api/webhooks/github";

function sign(body: string, secret = SECRET): string {
  return `sha256=${createHmac("sha256", secret).update(body).digest("hex")}`;
}

function makeRequest(options: {
  body: string;
  signature?: string;
  omitSignature?: boolean;
  githubHeaders?: boolean;
  event?: string;
}): Request {
  const headers = new Headers();
  if (!options.omitSignature) {
    headers.set("x-hub-signature-256", options.signature ?? sign(options.body));
  }
  if (options.githubHeaders) {
    headers.set("x-github-delivery", "synthesized-delivery");
    headers.set("x-github-event", options.event ?? "pull_request");
  }
  return new Request(URL, { method: "POST", headers, body: options.body });
}

function makeFailingStreamRequest(contentLength?: number): Request {
  const headers = new Headers({
    "x-hub-signature-256": `sha256=${"0".repeat(64)}`,
  });
  if (contentLength !== undefined) {
    headers.set("content-length", String(contentLength));
  }
  const body = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.error(new Error("synthesized body read failure"));
    },
  });
  return new Request(URL, {
    method: "POST",
    headers,
    body,
    // @ts-expect-error duplex is required by undici for a stream body
    duplex: "half",
  });
}

async function post(request: Request): Promise<Response> {
  // Request fixtures are signed before this wrapper; count only route HMACs.
  mockCreateHmac.mockClear();
  return POST(request);
}

function expectNoPipelineWork(): void {
  expect(mockCreateServiceClient).not.toHaveBeenCalled();
  expect(mockInsert).not.toHaveBeenCalled();
  expect(mockDeleteEq).not.toHaveBeenCalled();
  expect(mockResolveFounder).not.toHaveBeenCalled();
  expect(mockIsGranted).not.toHaveBeenCalled();
  expect(mockInngestSend).not.toHaveBeenCalled();
  expect(mockSendInngestWithRetry).not.toHaveBeenCalled();
  expect(mockGithubApiGet).not.toHaveBeenCalled();
  expect(mockAssertCustomerInstallationBound).not.toHaveBeenCalled();
  expect(mockIsCustomerInstallationBound).not.toHaveBeenCalled();
  expect(mockIsDraftPrCiRun).not.toHaveBeenCalled();
  expect(mockIsReconcilablePush).not.toHaveBeenCalled();
}

function expectSecretReport(): void {
  expect(mockSentryCaptureMessage).toHaveBeenCalledTimes(1);
  expect(mockSentryCaptureMessage).toHaveBeenCalledWith(
    "GitHub webhook secret unset",
    {
      level: "error",
      tags: { feature: "github-webhook", appKind: "ops", op: "secret" },
    },
  );
}

function expectSignatureReport(): void {
  expect(mockSentryCaptureMessage).toHaveBeenCalledTimes(1);
  expect(mockSentryCaptureMessage).toHaveBeenCalledWith(
    "GitHub webhook signature verification failed",
    {
      level: "error",
      tags: { feature: "github-webhook", appKind: "ops", op: "signature" },
      fingerprint: ["github-webhook", "signature"],
    },
  );
}

beforeEach(() => {
  vi.clearAllMocks();
  delete process.env.GITHUB_APP_WEBHOOK_SECRET;
  delete process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET;
  process.env.GITHUB_APP_WEBHOOK_SECRET = SECRET;

  mockCreateServiceClient.mockImplementation(() => ({
    from: (table: string) => {
      if (table === "processed_github_events") {
        return {
          insert: mockInsert,
          delete: () => ({ eq: mockDeleteEq }),
        };
      }
      throw new Error(`Unexpected table access: ${table}`);
    },
  }));
  mockInsert.mockResolvedValue({ error: null });
  mockDeleteEq.mockResolvedValue({ error: null });
  mockResolveFounder.mockResolvedValue({ kind: "found", founderId: "founder-1" });
  mockIsGranted.mockResolvedValue({ tier: "draft_one_click" });
  mockInngestSend.mockResolvedValue(undefined);
  mockSendInngestWithRetry.mockImplementation(
    async (operation: () => Promise<unknown>) => operation(),
  );
  mockGithubApiGet.mockResolvedValue([]);
  mockAssertCustomerInstallationBound.mockResolvedValue(undefined);
  mockIsCustomerInstallationBound.mockResolvedValue("bound");
  mockIsDraftPrCiRun.mockResolvedValue({ drop: false });
  mockIsReconcilablePush.mockReturnValue({
    ok: true,
    defaultBranch: "main",
    headSha: "1".repeat(40),
    beforeSha: "0".repeat(40),
    afterSha: "1".repeat(40),
    fullName: "octo/repo",
  });
});

describe("POST /api/webhooks/github — ops verify-and-drop contract", () => {
  it("exports only POST", () => {
    expect(Object.keys(githubRoute)).toEqual(["POST"]);
  });

  it("returns 200 {received:true} on a good ops HMAC with zero DB, binding, GitHub, or Inngest work", async () => {
    process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;
    const body = JSON.stringify({
      installation: { id: 42, account: { id: 999 } },
      action: "opened",
      repository: { full_name: "octo/repo", owner: { id: 999 } },
    });
    const res = await post(makeRequest({ body, githubHeaders: true }));

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockCreateHmac).toHaveBeenCalledWith("sha256", SECRET);
    expect(mockCreateHmac).not.toHaveBeenCalledWith("sha256", CUSTOMER_SECRET);
    expectNoPipelineWork();
    expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
  });

  it("acknowledges validly signed malformed JSON without parsing it", async () => {
    const parseSpy = vi.spyOn(JSON, "parse");
    let res: Response;
    try {
      res = await post(makeRequest({ body: "{not json", githubHeaders: true }));
      expect(parseSpy).not.toHaveBeenCalled();
    } finally {
      parseSpy.mockRestore();
    }

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectNoPipelineWork();
  });

  it("acknowledges a validly signed delivery when delivery and event headers are missing", async () => {
    const res = await post(makeRequest({ body: '{"installation":{"id":42}}' }));

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectNoPipelineWork();
  });

  it("returns 401 with the exact ops tags and fixed fingerprint on a bad signature", async () => {
    process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;
    const res = await post(
      makeRequest({ body: "{}", signature: `sha256=${"0".repeat(64)}` }),
    );

    expect(res.status).toBe(401);
    expectSignatureReport();
    expectNoPipelineWork();
    const reports = JSON.stringify({
      logs: mockLogger.error.mock.calls,
      sentry: mockSentryCaptureMessage.mock.calls,
    });
    expect(reports).not.toContain(SECRET);
    expect(reports).not.toContain(CUSTOMER_SECRET);
  });

  it("returns 401 and reports a missing signature header", async () => {
    const res = await post(makeRequest({ body: "{}", omitSignature: true }));

    expect(res.status).toBe(401);
    expectSignatureReport();
    expectNoPipelineWork();
  });

  it("does not trial the customer secret when the ops signature is invalid", async () => {
    process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;
    const res = await post(
      makeRequest({ body: "{}", signature: sign("{}", CUSTOMER_SECRET) }),
    );

    expect(res.status).toBe(401);
    expectSignatureReport();
    expect(mockCreateHmac).not.toHaveBeenCalledWith("sha256", CUSTOMER_SECRET);
    expectNoPipelineWork();
  });

  it.each([
    ["unset", null],
    ["empty", ""],
  ])("returns 500 and reports when the ops secret is %s, without customer fallback", async (_label, value) => {
    if (value === null) delete process.env.GITHUB_APP_WEBHOOK_SECRET;
    else process.env.GITHUB_APP_WEBHOOK_SECRET = value;
    process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;

    const res = await post(makeRequest({ body: "{}" }));

    expect(res.status).toBe(500);
    expectSecretReport();
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoPipelineWork();
  });
});

describe("POST /api/webhooks/github — bounded body read ordering", () => {
  it("returns 413 before HMAC when 1 MiB of three-byte characters exceeds the byte cap", async () => {
    const body = "€".repeat(MAX_BODY_BYTES);
    expect(Buffer.byteLength(body)).toBeGreaterThan(MAX_BODY_BYTES);
    expect(body.length).toBe(MAX_BODY_BYTES);

    const res = await post(makeRequest({ body }));

    expect(res.status).toBe(413);
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoPipelineWork();
  });

  it("returns 413 before reading or HMAC when Content-Length exceeds the cap", async () => {
    const res = await post(makeFailingStreamRequest(MAX_BODY_BYTES + 1));

    expect(res.status).toBe(413);
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoPipelineWork();
  });

  it("returns 400 before HMAC when the body read fails", async () => {
    const res = await post(makeFailingStreamRequest());

    expect(res.status).toBe(400);
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoPipelineWork();
  });
});
