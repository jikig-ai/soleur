import { createHmac } from "node:crypto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockCreateHmac,
  mockCreateServiceClient,
  mockFrom,
  mockInsert,
  mockDeleteEq,
  mockResolveFounder,
  mockLogger,
  mockInngestSend,
  mockIsGranted,
  mockSentryCaptureMessage,
  mockSentryCaptureException,
  mockReportSilentFallback,
  mockGithubApiGet,
  mockAssertCustomerInstallationBound,
  mockIsAllowedCustomerInstallationAccount,
} = vi.hoisted(() => ({
  mockCreateHmac: vi.fn(),
  mockCreateServiceClient: vi.fn(),
  mockFrom: vi.fn(),
  mockInsert: vi.fn(),
  mockDeleteEq: vi.fn(),
  mockResolveFounder: vi.fn(),
  mockLogger: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
  mockInngestSend: vi.fn(),
  mockIsGranted: vi.fn(),
  mockSentryCaptureMessage: vi.fn(),
  mockSentryCaptureException: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockGithubApiGet: vi.fn(),
  mockAssertCustomerInstallationBound: vi.fn(),
  mockIsAllowedCustomerInstallationAccount: vi.fn(),
}));

// Wrap the real primitive so ordering assertions can distinguish fixture HMACs
// from the route's HMAC without replacing signature verification with a mock.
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
  DOGFOOD_ACCOUNT_IDS: [424242001],
  isAllowedCustomerInstallationAccount: mockIsAllowedCustomerInstallationAccount,
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
}));
vi.mock("@/server/session-sync", () => ({
  WORKSPACE_RECONCILE_REQUESTED_EVENT: "platform/workspace.reconcile.requested",
  WORKSPACE_RECONCILE_SCHEMA_V: "3",
}));

import { POST } from "@/app/api/webhooks/github-customer/route";
import { InstallationNotBoundError } from "@/server/github/installation-errors";
import { MAX_WEBHOOK_BODY_BYTES } from "@/server/webhooks/verify-signature";

const CUSTOMER_SECRET = "synthesized-customer-webhook-secret";
const OPS_SECRET = "synthesized-ops-webhook-secret-distinct";
const OWNER_ID = 424242001;
const INSTALLATION_ID = 42;
const DELIVERY_ID = "delivery-customer-abc-123";
const FOUNDER_ID = "founder-customer-1";
const FULL_NAME = "octo/Hello-World";
const URL = "https://example.test/api/webhooks/github-customer";
const HEAD_SHA = "abc1234567890abcdef1234567890abcdef12345";
const BEFORE_SHA = "def4567890abcdef1234567890abcdef12345678";
const SENSITIVE_LOGIN = "synthesized-login-that-must-not-leak";
const SENSITIVE_REPO = "synthesized-org/synthesized-private-repo";
const SENSITIVE_EXCERPT = "synthesized-body-excerpt-that-must-not-leak";

function sign(body: string | Uint8Array, secret = CUSTOMER_SECRET): string {
  const bytes = typeof body === "string" ? Buffer.from(body, "utf8") : Buffer.from(body);
  return `sha256=${createHmac("sha256", secret).update(bytes).digest("hex")}`;
}

function defaultBody(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    installation: { id: INSTALLATION_ID, account: { id: OWNER_ID } },
    action: "opened",
    repository: { full_name: FULL_NAME, owner: { id: OWNER_ID } },
    ...overrides,
  };
}

function sensitiveBody(): Record<string, unknown> {
  return {
    installation: {
      id: INSTALLATION_ID,
      account: { id: OWNER_ID, login: SENSITIVE_LOGIN },
    },
    action: SENSITIVE_EXCERPT,
    repository: {
      full_name: SENSITIVE_REPO,
      owner: { id: OWNER_ID, login: SENSITIVE_LOGIN },
    },
    pull_request: { number: 7, title: SENSITIVE_EXCERPT },
  };
}

function makeRequest(options: {
  body: object | string;
  signature?: string;
  signingSecret?: string;
  deliveryId?: string;
  event?: string;
  omitSignature?: boolean;
  omitDelivery?: boolean;
  omitEvent?: boolean;
  contentLength?: string;
}): Request {
  const raw = typeof options.body === "string" ? options.body : JSON.stringify(options.body);
  const headers = new Headers();
  if (!options.omitSignature) {
    headers.set(
      "x-hub-signature-256",
      options.signature ?? sign(raw, options.signingSecret ?? CUSTOMER_SECRET),
    );
  }
  if (!options.omitDelivery) {
    headers.set("x-github-delivery", options.deliveryId ?? DELIVERY_ID);
  }
  if (!options.omitEvent) headers.set("x-github-event", options.event ?? "pull_request");
  if (options.contentLength !== undefined) {
    headers.set("content-length", options.contentLength);
  }
  return new Request(URL, { method: "POST", headers, body: raw });
}

function makeStreamRequest(
  chunks: Uint8Array[],
  options: {
    signature?: string;
    signingSecret?: string;
    event?: string;
    contentLength?: string;
  } = {},
): Request {
  let index = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      const chunk = chunks[index];
      index += 1;
      if (chunk === undefined) controller.close();
      else controller.enqueue(chunk);
    },
  });
  const bytes = Buffer.concat(chunks);
  const headers = new Headers({
    "x-hub-signature-256":
      options.signature ?? sign(bytes, options.signingSecret ?? CUSTOMER_SECRET),
    "x-github-delivery": DELIVERY_ID,
    "x-github-event": options.event ?? "pull_request",
  });
  if (options.contentLength !== undefined) {
    headers.set("content-length", options.contentLength);
  }
  return new Request(URL, {
    method: "POST",
    headers,
    body: stream,
    // @ts-expect-error -- undici requires duplex for a ReadableStream body.
    duplex: "half",
  });
}

function makeFailingStreamRequest(): Request {
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.error(new Error("synthesized body read failure"));
    },
  });
  return new Request(URL, {
    method: "POST",
    headers: {
      "x-hub-signature-256": `sha256=${"0".repeat(64)}`,
      "x-github-delivery": DELIVERY_ID,
      "x-github-event": "pull_request",
    },
    body: stream,
    // @ts-expect-error -- undici requires duplex for a ReadableStream body.
    duplex: "half",
  });
}

async function post(request: Request): Promise<Response> {
  // Fixtures are signed before this wrapper; count only route HMACs.
  mockCreateHmac.mockClear();
  return POST(request);
}

function postBody(
  body: object | string = defaultBody(),
  event = "pull_request",
): Promise<Response> {
  return post(makeRequest({ body, event }));
}

function expectNoPipelineWork(): void {
  expect(mockCreateServiceClient).not.toHaveBeenCalled();
  expect(mockFrom).not.toHaveBeenCalled();
  expect(mockInsert).not.toHaveBeenCalled();
  expect(mockDeleteEq).not.toHaveBeenCalled();
  expect(mockResolveFounder).not.toHaveBeenCalled();
  expect(mockIsGranted).not.toHaveBeenCalled();
  expect(mockInngestSend).not.toHaveBeenCalled();
  expect(mockGithubApiGet).not.toHaveBeenCalled();
}

function expectNoBindingOrPipelineWork(): void {
  expect(mockAssertCustomerInstallationBound).not.toHaveBeenCalled();
  expectNoPipelineWork();
}

function expectBoundFixture(): void {
  // Meta-assertion for the fixture itself: a bound delivery must reach the
  // spied service client's .from, rather than passing via an unused DB mock.
  expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(INSTALLATION_ID);
  expect(mockCreateServiceClient).toHaveBeenCalledTimes(1);
  expect(mockFrom).toHaveBeenCalledWith("processed_github_events");
  expect(mockInsert).toHaveBeenCalledWith({ delivery_id: DELIVERY_ID });
}

function expectSignatureReport(): void {
  expect(mockSentryCaptureMessage).toHaveBeenCalledTimes(1);
  expect(mockSentryCaptureMessage).toHaveBeenCalledWith(
    "Customer GitHub webhook signature verification failed",
    {
      level: "error",
      tags: { feature: "github-webhook", op: "signature", appKind: "customer" },
      extra: { deliveryId: DELIVERY_ID },
      fingerprint: ["github-webhook", "signature"],
    },
  );
}

function expectSanitizedOwnerDrop(githubEvent = "pull_request"): void {
  expectNoBindingOrPipelineWork();
  expect(mockLogger.info).toHaveBeenCalledTimes(1);
  expect(mockLogger.info).toHaveBeenCalledWith(
    {
      deliveryId: DELIVERY_ID,
      githubEvent,
      installationId: INSTALLATION_ID,
      reason: "installation_not_bound",
    },
    "Customer GitHub webhook: owner pre-filter declined delivery",
  );
  expect(mockLogger.warn).not.toHaveBeenCalled();
  expect(mockLogger.error).not.toHaveBeenCalled();
  expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
  expect(mockSentryCaptureException).not.toHaveBeenCalled();
  expect(mockReportSilentFallback).not.toHaveBeenCalled();

  const serialized = JSON.stringify({
    info: mockLogger.info.mock.calls,
    warn: mockLogger.warn.mock.calls,
    error: mockLogger.error.mock.calls,
    sentryMessage: mockSentryCaptureMessage.mock.calls,
    sentryException: mockSentryCaptureException.mock.calls,
    report: mockReportSilentFallback.mock.calls,
  });
  for (const marker of [
    SENSITIVE_LOGIN,
    SENSITIVE_REPO,
    SENSITIVE_EXCERPT,
    '"account"',
    '"owner"',
    '"repository"',
    "rawBody",
  ]) {
    expect(serialized).not.toContain(marker);
  }
}

function expectSanitizedBindingDrop(): void {
  expect(mockLogger.info).toHaveBeenCalledTimes(1);
  expect(mockLogger.info).toHaveBeenCalledWith(
    {
      deliveryId: DELIVERY_ID,
      githubEvent: "pull_request",
      installationId: INSTALLATION_ID,
      reason: "installation_not_bound",
    },
    "Customer GitHub webhook: installation not bound — dropping",
  );
  expect(mockLogger.warn).not.toHaveBeenCalled();
  expect(mockLogger.error).not.toHaveBeenCalled();
  expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
  expect(mockSentryCaptureException).not.toHaveBeenCalled();
  expect(mockReportSilentFallback).not.toHaveBeenCalled();

  const serialized = JSON.stringify({
    info: mockLogger.info.mock.calls,
    warn: mockLogger.warn.mock.calls,
    error: mockLogger.error.mock.calls,
    sentryMessage: mockSentryCaptureMessage.mock.calls,
    sentryException: mockSentryCaptureException.mock.calls,
    report: mockReportSilentFallback.mock.calls,
  });
  for (const marker of [
    SENSITIVE_LOGIN,
    SENSITIVE_REPO,
    SENSITIVE_EXCERPT,
    '"account"',
    '"owner"',
    '"repository"',
    "rawBody",
  ]) {
    expect(serialized).not.toContain(marker);
  }
}

beforeEach(() => {
  vi.clearAllMocks();
  // Never inherit either Doppler value: each test starts with known, distinct
  // secrets and tests that need another state explicitly replace them.
  delete process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET;
  delete process.env.GITHUB_APP_WEBHOOK_SECRET;
  process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;
  process.env.GITHUB_APP_WEBHOOK_SECRET = OPS_SECRET;

  mockCreateServiceClient.mockImplementation(() => ({ from: mockFrom }));
  mockFrom.mockImplementation((table: string) => {
    if (table === "processed_github_events") {
      return {
        insert: mockInsert,
        delete: () => ({ eq: mockDeleteEq }),
      };
    }
    throw new Error(`Unexpected table access in customer webhook: ${table}`);
  });
  mockInsert.mockResolvedValue({ error: null });
  mockDeleteEq.mockResolvedValue({ error: null });
  mockResolveFounder.mockResolvedValue({ kind: "found", founderId: FOUNDER_ID });
  mockIsGranted.mockResolvedValue({ tier: "draft_one_click" });
  mockInngestSend.mockResolvedValue(undefined);
  mockGithubApiGet.mockResolvedValue([]);
  mockAssertCustomerInstallationBound.mockResolvedValue(undefined);
  mockIsAllowedCustomerInstallationAccount.mockImplementation(
    (accountId: number) => accountId === 424242001,
  );
});

afterEach(() => {
  vi.useRealTimers();
  delete process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET;
  delete process.env.GITHUB_APP_WEBHOOK_SECRET;
});

describe("POST /api/webhooks/github-customer — verification and headers", () => {
  it("rejects a request signed with the distinct ops secret", async () => {
    const res = await post(
      makeRequest({ body: defaultBody(), signingSecret: OPS_SECRET }),
    );

    expect(res.status).toBe(401);
    expectSignatureReport();
    expect(mockCreateHmac).toHaveBeenCalledWith("sha256", CUSTOMER_SECRET);
    expect(mockCreateHmac).not.toHaveBeenCalledWith("sha256", OPS_SECRET);
    expectNoBindingOrPipelineWork();
  });

  it("returns 500 and reports equal ops/customer secrets before HMAC or DB", async () => {
    process.env.GITHUB_APP_WEBHOOK_SECRET = CUSTOMER_SECRET;
    const res = await post(
      makeRequest({ body: "{}", signature: `sha256=${"0".repeat(64)}` }),
    );

    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Server misconfigured" });
    expect(mockSentryCaptureMessage).toHaveBeenCalledWith(
      "Customer and ops webhook secrets are equal",
      {
        level: "error",
        tags: { feature: "github-webhook", op: "secret", appKind: "customer" },
      },
    );
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });

  it.each([
    ["unset", null],
    ["empty", ""],
  ])("returns 500 and reports when the customer secret is %s", async (_label, value) => {
    if (value === null) delete process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET;
    else process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET = value;

    const res = await post(makeRequest({ body: "{}" }));

    expect(res.status).toBe(500);
    expect(mockSentryCaptureMessage).toHaveBeenCalledWith(
      "Customer GitHub webhook secret unset",
      {
        level: "error",
        tags: { feature: "github-webhook", op: "secret", appKind: "customer" },
      },
    );
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });

  it("returns 401 with the exact customer tag and fixed fingerprint on a bad signature", async () => {
    const res = await post(
      makeRequest({
        body: defaultBody(),
        signature: `sha256=${"0".repeat(64)}`,
      }),
    );

    expect(res.status).toBe(401);
    expectSignatureReport();
    expectNoBindingOrPipelineWork();
    const reports = JSON.stringify({
      logs: mockLogger.error.mock.calls,
      sentry: mockSentryCaptureMessage.mock.calls,
    });
    expect(reports).not.toContain(CUSTOMER_SECRET);
    expect(reports).not.toContain(OPS_SECRET);
  });

  it("returns 401 when the signature header is missing", async () => {
    const res = await post(makeRequest({ body: defaultBody(), omitSignature: true }));

    expect(res.status).toBe(401);
    expectSignatureReport();
    expectNoBindingOrPipelineWork();
  });

  it.each([
    [{ omitDelivery: true }, "Missing x-github-delivery"],
    [{ omitEvent: true }, "Missing x-github-event"],
  ])("returns 400 for required GitHub headers: %s", async (headerOption, message) => {
    const res = await post(makeRequest({ body: defaultBody(), ...headerOption }));

    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: message });
    expect(mockCreateHmac).toHaveBeenCalledTimes(1);
    expectNoBindingOrPipelineWork();
  });

  it("returns 400 for validly signed malformed JSON", async () => {
    const res = await postBody("{not json");

    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "Malformed body" });
    expect(mockLogger.error).toHaveBeenCalledWith(
      expect.objectContaining({ deliveryId: DELIVERY_ID }),
      "Customer GitHub webhook: body is not valid JSON",
    );
    expectNoBindingOrPipelineWork();
  });

  it("drops a supported event with no installation.id before binding or DB", async () => {
    const res = await postBody({
      repository: { full_name: FULL_NAME, owner: { id: OWNER_ID } },
    });

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectNoBindingOrPipelineWork();
  });
});

describe("POST /api/webhooks/github-customer — bounded body reads", () => {
  it("returns 413 before reading or HMAC when declared Content-Length exceeds the cap", async () => {
    const getReader = vi.fn();
    const request = {
      headers: new Headers({
        "content-length": String(MAX_WEBHOOK_BODY_BYTES + 1),
        "x-hub-signature-256": `sha256=${"0".repeat(64)}`,
        "x-github-delivery": DELIVERY_ID,
        "x-github-event": "pull_request",
      }),
      body: { getReader },
    } as unknown as Request;

    const res = await post(request);

    expect(res.status).toBe(413);
    expect(getReader).not.toHaveBeenCalled();
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });

  it("returns 413 for an understated Content-Length when streamed bytes exceed the cap", async () => {
    const bytes = Buffer.alloc(MAX_WEBHOOK_BODY_BYTES + 1, 0x61);
    const request = makeStreamRequest(
      [bytes.subarray(0, MAX_WEBHOOK_BODY_BYTES), bytes.subarray(MAX_WEBHOOK_BODY_BYTES)],
      { contentLength: "1" },
    );

    const res = await post(request);

    expect(res.status).toBe(413);
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });

  it("counts streamed UTF-8 bytes rather than UTF-16 units for three-byte characters", async () => {
    const raw = "€".repeat(Math.floor(MAX_WEBHOOK_BODY_BYTES / 3) + 1);
    const bytes = Buffer.from(raw, "utf8");
    expect(raw.length).toBeLessThan(MAX_WEBHOOK_BODY_BYTES);
    expect(bytes.byteLength).toBeGreaterThan(MAX_WEBHOOK_BODY_BYTES);

    const res = await post(
      makeStreamRequest([
        bytes.subarray(0, MAX_WEBHOOK_BODY_BYTES),
        bytes.subarray(MAX_WEBHOOK_BODY_BYTES),
      ]),
    );

    expect(res.status).toBe(413);
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });

  it("accepts a real-HMAC body exactly at the byte cap", async () => {
    const prefix = JSON.stringify({
      installation: { id: INSTALLATION_ID },
      repository: { owner: { id: OWNER_ID } },
      padding: "",
    });
    const raw = prefix + " ".repeat(MAX_WEBHOOK_BODY_BYTES - Buffer.byteLength(prefix));
    expect(Buffer.byteLength(raw)).toBe(MAX_WEBHOOK_BODY_BYTES);

    const res = await post(
      makeRequest({
        body: raw,
        event: "installation_repositories",
        contentLength: String(MAX_WEBHOOK_BODY_BYTES),
      }),
    );

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockCreateHmac).toHaveBeenCalledTimes(1);
    expect(mockCreateHmac).toHaveBeenCalledWith("sha256", CUSTOMER_SECRET);
    expectNoBindingOrPipelineWork();
  });

  it("returns 400 before HMAC when the body stream fails", async () => {
    const res = await post(makeFailingStreamRequest());

    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "Malformed body" });
    expect(mockCreateHmac).not.toHaveBeenCalled();
    expectNoBindingOrPipelineWork();
  });
});

describe("POST /api/webhooks/github-customer — owner and binding pre-filters", () => {
  it("uses repository.owner.id when it differs from installation.account.id", async () => {
    const res = await postBody(
      defaultBody({
        installation: { id: INSTALLATION_ID, account: { id: 999 } },
        repository: { full_name: FULL_NAME, owner: { id: OWNER_ID } },
      }),
    );

    expect(res.status).toBe(200);
    expect(mockInngestSend).toHaveBeenCalledTimes(1);
    expectBoundFixture();
  });

  it("uses installation.account.id only when repository is absent", async () => {
    const res = await postBody(
      {
        installation: { id: INSTALLATION_ID, account: { id: OWNER_ID } },
        ref: "refs/heads/main",
        before: BEFORE_SHA,
        after: HEAD_SHA,
      },
      "push",
    );

    expect(res.status).toBe(200);
    expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(INSTALLATION_ID);
    expect(mockCreateServiceClient).toHaveBeenCalledTimes(1);
    // The fallback passed the owner gate; this repository-less push then drops
    // in the real reconcile filter before any table access or dispatch.
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
  });

  it("does not fall back to installation.account when a present repository has no owner", async () => {
    const res = await postBody({
      ...sensitiveBody(),
      repository: { full_name: SENSITIVE_REPO, owner: null },
    });

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectSanitizedOwnerDrop();
  });

  it("drops a non-dogfood repository owner even when installation.account is dogfood", async () => {
    const res = await postBody({
      ...sensitiveBody(),
      repository: {
        full_name: SENSITIVE_REPO,
        owner: { id: 999, login: SENSITIVE_LOGIN },
      },
    });

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectSanitizedOwnerDrop();
  });

  it("sanitizes a non-dogfood installation-account fallback when repository is absent", async () => {
    const res = await postBody(
      {
        installation: {
          id: INSTALLATION_ID,
          account: { id: 999, login: SENSITIVE_LOGIN },
        },
        ref: `refs/heads/${SENSITIVE_REPO}`,
        before: BEFORE_SHA,
        after: HEAD_SHA,
        pusher: { name: SENSITIVE_LOGIN },
        commits: [{ message: SENSITIVE_EXCERPT }],
      },
      "push",
    );

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectSanitizedOwnerDrop("push");
  });

  it("T7: passes both (ownerId, installationId) to isAllowedCustomerInstallationAccount and drops pinned installation_id mismatch pre-network", async () => {
    mockIsAllowedCustomerInstallationAccount.mockImplementation(
      (accountId: number, instId: number) =>
        accountId === OWNER_ID && instId === INSTALLATION_ID + 1,
    );

    const res = await postBody(sensitiveBody());

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockIsAllowedCustomerInstallationAccount).toHaveBeenCalledWith(
      OWNER_ID,
      INSTALLATION_ID,
    );
    expectSanitizedOwnerDrop();
  });

  it.each(["unbound", "unknown"])(
    "returns a sanitized 200 for an %s installation with zero DB or Inngest calls",
    async (_state) => {
      mockAssertCustomerInstallationBound.mockRejectedValue(
        new InstallationNotBoundError(INSTALLATION_ID),
      );

      const res = await postBody(sensitiveBody());

      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ received: true });
      expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(INSTALLATION_ID);
      expectNoPipelineWork();
      expectSanitizedBindingDrop();
    },
  );

  it("drops a forged dogfood payload id when the binding lookup resolves another account", async () => {
    // The real binding assertion maps a non-dogfood lookup account to this
    // error; the payload's forged owner id must not bypass that positive check.
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(INSTALLATION_ID),
    );

    const res = await postBody(sensitiveBody());

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(INSTALLATION_ID);
    expectNoPipelineWork();
    expectSanitizedBindingDrop();
  });

  it("propagates credential errors instead of mislabeling them as unbound", async () => {
    const credentialError = Object.assign(new Error("synthesized credential failure"), {
      name: "GitHubCredentialError",
      code: "bad_credentials",
    });
    mockAssertCustomerInstallationBound.mockRejectedValue(credentialError);

    await expect(postBody(sensitiveBody())).rejects.toBe(credentialError);

    expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(INSTALLATION_ID);
    expectNoPipelineWork();
    expect(mockLogger.warn).not.toHaveBeenCalled();
    expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
  });

  it.each([
    "installation_repositories",
    "check_suite",
    "repository_advisory",
    "secret_scanning_alert",
  ])("drops out-of-table %s before binding and DB", async (event) => {
    const res = await postBody(defaultBody(), event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectNoBindingOrPipelineWork();
  });
});

describe("POST /api/webhooks/github-customer — dedup, grants, and dispatch recovery", () => {
  it("returns 200 without dispatch on a dedup replay (23505)", async () => {
    mockInsert.mockResolvedValueOnce({ error: { code: "23505" } });

    const res = await postBody();

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectBoundFixture();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockDeleteEq).not.toHaveBeenCalled();
    expect(mockLogger.info).toHaveBeenCalledWith(
      { deliveryId: DELIVERY_ID, githubEvent: "pull_request" },
      expect.stringContaining("replay"),
    );
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
  });

  it("returns 500 and reports a non-conflict dedup DB error with customer tags", async () => {
    const dbError = { code: "08006", message: "synthesized connection loss" };
    mockInsert.mockResolvedValueOnce({ error: dbError });

    const res = await postBody();

    expect(res.status).toBe(500);
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockDeleteEq).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).toHaveBeenCalledWith(dbError, {
      tags: { feature: "github-webhook", op: "dedup-insert", appKind: "customer" },
      extra: { deliveryId: DELIVERY_ID, githubEvent: "pull_request" },
    });
  });

  it("releases a claimed row after dispatch failure and processes a later redelivery", async () => {
    const dispatchError = new Error("synthesized non-transient dispatch failure");
    mockInngestSend
      .mockRejectedValueOnce(dispatchError)
      .mockResolvedValueOnce(undefined);

    const first = await postBody();

    expect(first.status).toBe(500);
    expect(mockInngestSend).toHaveBeenCalledTimes(1);
    expect(mockDeleteEq).toHaveBeenCalledWith("delivery_id", DELIVERY_ID);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      { name: dispatchError.name, message: dispatchError.message },
      expect.objectContaining({
        feature: "github-webhook",
        op: "inngest-send",
        tags: { appKind: "customer" },
        extra: {
          deliveryId: DELIVERY_ID,
          actionClass: "engineering.pr_review_pending",
          founderId: FOUNDER_ID,
        },
      }),
    );

    const second = await postBody();

    expect(second.status).toBe(200);
    expect(mockInngestSend).toHaveBeenCalledTimes(2);
    expect(mockInsert).toHaveBeenCalledTimes(2);
    expect(mockDeleteEq).toHaveBeenCalledTimes(1);
  });

  it("retries a transient fetch failure and succeeds without releasing the claim", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    try {
      mockInngestSend
        .mockRejectedValueOnce(new TypeError("fetch failed"))
        .mockResolvedValueOnce(undefined);

      const pending = postBody();
      await vi.runAllTimersAsync();
      const res = await pending;

      expect(res.status).toBe(200);
      expect(mockInngestSend).toHaveBeenCalledTimes(2);
      expect(mockDeleteEq).not.toHaveBeenCalled();
      expect(mockLogger.warn).toHaveBeenCalledWith(
        expect.objectContaining({
          attempt: 1,
          maxAttempts: 3,
          feature: "github-webhook",
          deliveryId: DELIVERY_ID,
        }),
        expect.stringContaining("retrying"),
      );
      expect(mockSentryCaptureException).not.toHaveBeenCalled();
    } finally {
      vi.useRealTimers();
    }
  });

  it("releases the claim after all transient retries are exhausted", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    try {
      const fetchError = new TypeError("fetch failed");
      mockInngestSend
        .mockRejectedValueOnce(fetchError)
        .mockRejectedValueOnce(fetchError)
        .mockRejectedValueOnce(fetchError);

      const pending = postBody();
      await vi.runAllTimersAsync();
      const res = await pending;

      expect(res.status).toBe(500);
      expect(mockInngestSend).toHaveBeenCalledTimes(3);
      expect(mockDeleteEq).toHaveBeenCalledWith("delivery_id", DELIVERY_ID);
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        { name: fetchError.name, message: fetchError.message },
        expect.objectContaining({
          feature: "github-webhook",
          op: "inngest-send",
          tags: { appKind: "customer" },
        }),
      );
    } finally {
      vi.useRealTimers();
    }
  });

  it("returns 200 without dedup or dispatch when no active grant exists", async () => {
    mockIsGranted.mockResolvedValueOnce(null);

    const res = await postBody();

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockIsGranted).toHaveBeenCalledWith(
      expect.anything(),
      FOUNDER_ID,
      "engineering.pr_review_pending",
    );
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockLogger.info).toHaveBeenCalledWith(
      {
        founderId: FOUNDER_ID,
        actionClass: "engineering.pr_review_pending",
        deliveryId: DELIVERY_ID,
      },
      "GitHub webhook: no active scope_grant — skip inngest.send (fail-closed)",
    );
    expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
  });
});

describe("POST /api/webhooks/github-customer — founder resolution and payload routing", () => {
  it("forwards the raw payload and grant tier with the repo-scoped customer resolver", async () => {
    const payload = defaultBody({ pull_request: { number: 7, title: "Synthesized title" } });
    const raw = JSON.stringify(payload);

    const res = await post(makeRequest({ body: payload }));

    expect(res.status).toBe(200);
    expectBoundFixture();
    expect(mockResolveFounder).toHaveBeenCalledWith(
      INSTALLATION_ID,
      "https://github.com/octo/Hello-World",
      expect.anything(),
      { appKind: "customer" },
    );
    expect(mockInngestSend).toHaveBeenCalledTimes(1);
    const sent = mockInngestSend.mock.calls[0][0];
    expect(sent).toEqual(
      expect.objectContaining({
        id: `github-${DELIVERY_ID}`,
        name: "engineering.pr_review_pending",
        v: "1",
        data: expect.objectContaining({
          founderId: FOUNDER_ID,
          installationId: INSTALLATION_ID,
          deliveryId: DELIVERY_ID,
          githubEvent: "pull_request",
          action: "opened",
          tier: "draft_one_click",
          rawBody: raw,
        }),
      }),
    );
    expect(sent).not.toHaveProperty("appKind");
    expect(sent.data).not.toHaveProperty("appKind");
    expect(mockInsert.mock.invocationCallOrder[0]).toBeLessThan(
      mockInngestSend.mock.invocationCallOrder[0],
    );
  });

  it("routes issues to the triage action class", async () => {
    const res = await postBody(defaultBody(), "issues");

    expect(res.status).toBe(200);
    expect(mockInngestSend).toHaveBeenCalledWith(
      expect.objectContaining({ name: "triage.p0p1_issue" }),
    );
  });

  it("drops a non-failure workflow_run before founder, grant, dedup, or GitHub lookup", async () => {
    const res = await postBody(
      defaultBody({ workflow_run: { conclusion: "success" } }),
      "workflow_run",
    );

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockCreateServiceClient).toHaveBeenCalledTimes(1);
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockResolveFounder).not.toHaveBeenCalled();
    expect(mockIsGranted).not.toHaveBeenCalled();
    expect(mockGithubApiGet).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
  });

  it("routes a failure workflow_run to engineering.ci_failed after claiming dedup", async () => {
    const res = await postBody(
      defaultBody({ workflow_run: { conclusion: "failure" } }),
      "workflow_run",
    );

    expect(res.status).toBe(200);
    expectBoundFixture();
    expect(mockInngestSend).toHaveBeenCalledWith(
      expect.objectContaining({ name: "engineering.ci_failed" }),
    );
    expect(mockInsert.mock.invocationCallOrder[0]).toBeLessThan(
      mockInngestSend.mock.invocationCallOrder[0],
    );
  });

  it("returns 404 when no founder owns the installation", async () => {
    mockResolveFounder.mockResolvedValueOnce({ kind: "none" });

    const res = await postBody();

    expect(res.status).toBe(404);
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockIsGranted).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockLogger.warn).toHaveBeenCalledWith(
      {
        installationId: INSTALLATION_ID,
        deliveryId: DELIVERY_ID,
        githubEvent: "pull_request",
      },
      "GitHub webhook: no founder for installation_id — 404",
    );
  });

  it("fails closed on an ambiguous founder and reports with customer tags", async () => {
    mockResolveFounder.mockResolvedValueOnce({ kind: "ambiguous", count: 2 });

    const res = await postBody();

    expect(res.status).toBe(404);
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockIsGranted).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).toHaveBeenCalledWith(
      new Error("ambiguous founder for installation (>1 solo workspaces)"),
      {
        level: "error",
        tags: { feature: "github-webhook", op: "founder-ambiguous", appKind: "customer" },
        extra: { installationId: INSTALLATION_ID, deliveryId: DELIVERY_ID, count: 2 },
      },
    );
  });

  it("returns a re-drivable 500 on founder DB error without double-reporting or dedup", async () => {
    mockResolveFounder.mockResolvedValueOnce({ kind: "db-error" });

    const res = await postBody();

    expect(res.status).toBe(500);
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockIsGranted).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockLogger.error).toHaveBeenCalledWith(
      { installationId: INSTALLATION_ID, deliveryId: DELIVERY_ID },
      "GitHub webhook: founder resolution DB error",
    );
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("returns 404 without resolver or dedup when a non-push repository has no full_name", async () => {
    const res = await postBody(
      defaultBody({ repository: { owner: { id: OWNER_ID } } }),
    );

    expect(res.status).toBe(404);
    expect(mockResolveFounder).not.toHaveBeenCalled();
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
  });
});

describe("POST /api/webhooks/github-customer — push reconcile", () => {
  function pushBody(overrides: Record<string, unknown> = {}): Record<string, unknown> {
    return {
      installation: {
        id: INSTALLATION_ID,
        account: { id: OWNER_ID },
        synthesizedExtra: "ignored",
      },
      ref: "refs/heads/main",
      before: BEFORE_SHA,
      after: HEAD_SHA,
      repository: {
        default_branch: "main",
        full_name: "Octo/Hello-World",
        owner: { id: OWNER_ID },
        synthesizedExtra: "ignored",
      },
      synthesizedExtra: { nested: true },
      ...overrides,
    };
  }

  it("dispatches a bound mixed-case push with extra fields exactly once and no appKind payload property", async () => {
    const res = await postBody(pushBody(), "push");

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expectBoundFixture();
    expect(mockInngestSend).toHaveBeenCalledTimes(1);
    const sent = mockInngestSend.mock.calls[0][0];
    expect(sent).toEqual(
      expect.objectContaining({
        id: `github-${DELIVERY_ID}`,
        name: "platform/workspace.reconcile.requested",
        v: "3",
        data: expect.objectContaining({
          installationId: INSTALLATION_ID,
          deliveryId: DELIVERY_ID,
          defaultBranch: "main",
          headSha: HEAD_SHA,
          beforeSha: BEFORE_SHA,
          fullName: "Octo/Hello-World",
          pushReceivedAt: expect.any(Number),
        }),
      }),
    );
    expect(sent).not.toHaveProperty("appKind");
    expect(sent.data).not.toHaveProperty("appKind");
    expect(sent.data).not.toHaveProperty("founderId");
    expect(mockResolveFounder).not.toHaveBeenCalled();
    expect(mockIsGranted).not.toHaveBeenCalled();
    expect(mockInsert.mock.invocationCallOrder[0]).toBeLessThan(
      mockInngestSend.mock.invocationCallOrder[0],
    );
  });

  it("drops a non-reconcilable tag push before dedup or dispatch", async () => {
    const res = await postBody(pushBody({ ref: "refs/tags/v1.0.0" }), "push");

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockLogger.warn).toHaveBeenCalledWith(
      expect.objectContaining({ deliveryId: DELIVERY_ID, reason: "non-branch-ref" }),
      "GitHub webhook push: not reconcilable — drop",
    );
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
  });

  it("releases a push claim and uses the customer push Sentry tag on dispatch failure", async () => {
    const dispatchError = new Error("synthesized push dispatch failure");
    mockInngestSend.mockRejectedValueOnce(dispatchError);

    const res = await postBody(pushBody(), "push");

    expect(res.status).toBe(500);
    expect(mockInngestSend).toHaveBeenCalledTimes(1);
    expect(mockDeleteEq).toHaveBeenCalledWith("delivery_id", DELIVERY_ID);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      { name: dispatchError.name, message: dispatchError.message },
      expect.objectContaining({
        feature: "github-webhook",
        op: "inngest-send-push",
        tags: { appKind: "customer" },
        extra: { deliveryId: DELIVERY_ID, installationId: INSTALLATION_ID },
      }),
    );
  });
});

describe("POST /api/webhooks/github-customer — draft CI filtering", () => {
  // This allowlist value is required to exercise the real production filter;
  // every installation, owner, PR, SHA, and delivery fixture is synthesized.
  const SCOPED_REPO = "jikig-ai/soleur";
  const CI_HEAD_SHA = "0123456789abcdef0123456789abcdef01234567";
  const LOOKUP_PATH = `/repos/${SCOPED_REPO}/commits/${CI_HEAD_SHA}/pulls?per_page=100`;

  function ciRunBody(run: Record<string, unknown> = {}): Record<string, unknown> {
    return defaultBody({
      repository: { full_name: SCOPED_REPO, owner: { id: OWNER_ID } },
      workflow_run: {
        name: "CI",
        path: ".github/workflows/ci.yml",
        event: "pull_request",
        conclusion: "failure",
        head_sha: CI_HEAD_SHA,
        pull_requests: [],
        ...run,
      },
    });
  }

  function pr(overrides: Record<string, unknown> = {}): Record<string, unknown> {
    return {
      number: 7,
      state: "open",
      draft: true,
      head: { sha: CI_HEAD_SHA, repo: { full_name: SCOPED_REPO } },
      ...overrides,
    };
  }

  function postCi(body: Record<string, unknown> = ciRunBody()): Promise<Response> {
    return post(makeRequest({ body, event: "workflow_run" }));
  }

  function expectCiCard(): void {
    expect(mockInsert).toHaveBeenCalledWith({ delivery_id: DELIVERY_ID });
    expect(mockInngestSend).toHaveBeenCalledWith(
      expect.objectContaining({ name: "engineering.ci_failed" }),
    );
  }

  it("drops a same-repository draft CI failure with no dedup, dispatch, or Sentry", async () => {
    mockGithubApiGet.mockResolvedValueOnce([pr()]);

    const res = await postCi();

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ received: true });
    expect(mockGithubApiGet).toHaveBeenCalledWith(
      INSTALLATION_ID,
      LOOKUP_PATH,
      expect.objectContaining({ signal: expect.any(AbortSignal) }),
    );
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
    expect(mockSentryCaptureException).not.toHaveBeenCalled();
    expect(mockSentryCaptureMessage).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLogger.info).toHaveBeenCalledWith(
      expect.objectContaining({
        deliveryId: DELIVERY_ID,
        installationId: INSTALLATION_ID,
        fullName: SCOPED_REPO,
        prNumber: 7,
        headSha: CI_HEAD_SHA,
      }),
      expect.stringContaining("draft PR CI run"),
    );
  });

  it("raises the card for a non-draft PR and claims dedup before dispatch", async () => {
    mockGithubApiGet.mockResolvedValueOnce([pr({ draft: false })]);

    const res = await postCi();

    expect(res.status).toBe(200);
    expectCiCard();
    expect(mockInsert.mock.invocationCallOrder[0]).toBeLessThan(
      mockInngestSend.mock.invocationCallOrder[0],
    );
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it.each([
    ["a fork head", { repo: { full_name: "someone/synthesized-fork" } }],
    ["a deleted fork", { repo: null }],
  ])("fails open for a draft with %s", async (_label, headExtra) => {
    mockGithubApiGet.mockResolvedValueOnce([
      pr({ head: { sha: CI_HEAD_SHA, ...headExtra } }),
    ]);

    const res = await postCi();

    expect(res.status).toBe(200);
    expectCiCard();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("does not perform the draft lookup when no scope grant exists", async () => {
    mockIsGranted.mockResolvedValueOnce(null);

    const res = await postCi();

    expect(res.status).toBe(200);
    expect(mockGithubApiGet).not.toHaveBeenCalled();
    expect(mockInsert).not.toHaveBeenCalled();
    expect(mockInngestSend).not.toHaveBeenCalled();
  });

  it("fails open on lookup error and mirrors it with the customer appKind tag", async () => {
    const boom = new Error("synthesized GitHub API 502");
    mockGithubApiGet.mockRejectedValueOnce(boom);

    const res = await postCi();

    expect(res.status).toBe(200);
    expectCiCard();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      { name: boom.name, message: boom.message },
      expect.objectContaining({
        feature: "github-webhook",
        tags: { appKind: "customer" },
        op: "draft-ci-lookup",
      }),
    );
  });

  it("fails open on ambiguous matching PRs and mirrors the customer tag", async () => {
    mockGithubApiGet.mockResolvedValueOnce([pr({ number: 7 }), pr({ number: 8 })]);

    const res = await postCi();

    expect(res.status).toBe(200);
    expectCiCard();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-webhook",
        tags: { appKind: "customer" },
        op: "draft-ci-ambiguous",
      }),
    );
  });

  it("rejects a malformed head SHA before the API path and fails open with customer tags", async () => {
    const res = await postCi(ciRunBody({ head_sha: "../../x?y=1" }));

    expect(res.status).toBe(200);
    expect(mockGithubApiGet).not.toHaveBeenCalled();
    expectCiCard();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-webhook",
        tags: { appKind: "customer" },
        op: "draft-ci-input",
      }),
    );
  });

  it("does not look up another repository's customer CI workflow", async () => {
    // Replace the complete repository after constructing the run fixture; the
    // workflow remains named CI but is outside the draft-light allowlist.
    const body = ciRunBody();
    body.repository = {
      full_name: "octo/synthesized-customer-repo",
      owner: { id: OWNER_ID },
    };

    const res = await postCi(body);

    expect(res.status).toBe(200);
    expect(mockGithubApiGet).not.toHaveBeenCalled();
    expectCiCard();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });
});
